param(
    [switch]$Restore
)

$ErrorActionPreference = "Stop"

function Assert-True($Condition, $Message) {
    if (-not $Condition) {
        Write-Host "[FAIL] $Message" -ForegroundColor Red
        exit 1
    }
    Write-Host "[PASS] $Message" -ForegroundColor Green
}

Write-Host "`n=== 1. Request Distribution Across Application Servers ===" -ForegroundColor Cyan
$servedBy = 1..10 | ForEach-Object {
    (curl.exe -sI http://localhost:8000/api/products | Select-String "X-Served-By").Line.Trim()
}
$dist = $servedBy | Group-Object
$dist | ForEach-Object { Write-Host "  $($_.Name) -> $($_.Count) requests" }
Assert-True ($dist.Count -ge 2) "Requests were distributed across $($dist.Count) backend instances"

Write-Host "`n=== 2. Application Server Failure (Stop backend-1) ===" -ForegroundColor Cyan
docker stop sport-fitness-backend-1 | Out-Null
try {
    $failoverCode = curl.exe -s -o NUL -w "%{http_code}" http://localhost:8081/api/products
    Assert-True ($failoverCode -eq "200") "Frontend/API remained accessible (HTTP $failoverCode) with backend-1 stopped"
} finally {
    docker start sport-fitness-backend-1 | Out-Null
    Start-Sleep -Seconds 2
}

Write-Host "`n=== 3. Baseline Order Before Database Failover ===" -ForegroundColor Cyan
$base = "http://localhost:8081/api"
$user = "resilience_" + (Get-Random)
Invoke-RestMethod -Method Post -Uri "$base/register" -ContentType "application/json" -Body (@{
    username = $user; email = "$user@example.com"; password = "Password123!"
} | ConvertTo-Json) | Out-Null
$login = Invoke-RestMethod -Method Post -Uri "$base/login" -ContentType "application/json" -Body (@{
    username = $user; password = "Password123!"
} | ConvertTo-Json)
$hdr = @{ Authorization = "Bearer $($login.token)" }

$productsBefore = Invoke-RestMethod -Uri "$base/products" -Headers $hdr
$targetProduct = $productsBefore[0]
$stockBefore = [int]$targetProduct.stock

Invoke-RestMethod -Method Post -Uri "$base/cart" -Headers $hdr -ContentType "application/json" -Body (@{
    product_id = $targetProduct.id; quantity = 1
} | ConvertTo-Json) | Out-Null
$order1 = Invoke-RestMethod -Method Post -Uri "$base/orders" -Headers $hdr -ContentType "application/json" -Body (@{
    idempotency_key = [guid]::NewGuid().ToString()
} | ConvertTo-Json)
Assert-True ($order1.id -gt 0) "Created baseline Order #$($order1.id) on pg-primary (initial stock: $stockBefore)"

Write-Host "`n=== 4. Primary DB Failure, Replica Promotion & Consistency ===" -ForegroundColor Cyan
$preRecovery = (docker exec -u postgres pg-replica psql -d shop -Atc "SELECT pg_is_in_recovery();").Trim()
Assert-True ($preRecovery -eq "t") "pg-replica is actively replicating in standby mode (pg_is_in_recovery = $preRecovery)"

docker stop pg-primary | Out-Null
docker exec -u postgres pg-replica psql -c "SELECT pg_promote();" | Out-Null
Start-Sleep -Seconds 4

$recovery = (docker exec -u postgres pg-replica psql -d shop -Atc "SELECT pg_is_in_recovery();").Trim()
Assert-True ($recovery -eq "f") "pg-replica promoted to writable primary (pg_is_in_recovery = $recovery)"

# Wait for HAProxy to detect pg-primary DOWN and pg-replica UP (up to 20s)
$ready = $false
for ($i = 0; $i -lt 10; $i++) {
    $csv = (Invoke-WebRequest -Uri "http://localhost:8404/;csv" -UseBasicParsing).Content
    if ($csv -match "postgres_primary,pg-primary,.*?,DOWN," -and $csv -match "postgres_primary,pg-replica,.*?,UP,") {
        $ready = $true; break
    }
    Start-Sleep -Seconds 2
}
Assert-True $ready "HAProxy switched active backend to pg-replica"

$ordersAfterFailover = Invoke-RestMethod -Uri "$base/orders" -Headers $hdr
Assert-True ((@($ordersAfterFailover | Where-Object { $_.id -eq $order1.id })).Count -eq 1) "Baseline Order #$($order1.id) survived failover"

# Place Order #2 after failover + test idempotency
Invoke-RestMethod -Method Post -Uri "$base/cart" -Headers $hdr -ContentType "application/json" -Body (@{
    product_id = $targetProduct.id; quantity = 2
} | ConvertTo-Json) | Out-Null
$idemKey = [guid]::NewGuid().ToString()
$order2 = Invoke-RestMethod -Method Post -Uri "$base/orders" -Headers $hdr -ContentType "application/json" -Body (@{
    idempotency_key = $idemKey
} | ConvertTo-Json)
$order2Dup = Invoke-RestMethod -Method Post -Uri "$base/orders" -Headers $hdr -ContentType "application/json" -Body (@{
    idempotency_key = $idemKey
} | ConvertTo-Json)
Assert-True ($order2.id -eq $order2Dup.id) "Idempotent Order #$($order2.id) created on promoted pg-replica without duplicate"

$stockAfter = [int](docker exec -u postgres pg-replica psql -d shop -Atc "SELECT stock FROM products WHERE id = $($targetProduct.id);").Trim()
$minStock = [int](docker exec -u postgres pg-replica psql -d shop -Atc "SELECT MIN(stock) FROM products;").Trim()
Assert-True ($stockAfter -eq ($stockBefore - 3)) "Stock decremented accurately ($stockBefore -> $stockAfter after ordering 1 + 2)"
Assert-True ($minStock -ge 0) "No negative stock in database (MIN(stock) = $minStock)"

if ($Restore) {
    Write-Host "`n=== Restoring Clean Primary/Replica Stack ===" -ForegroundColor Cyan
    docker compose down -v | Out-Null
    docker compose up -d | Out-Null
    Write-Host "Clean primary/replica stack restored." -ForegroundColor Yellow
} else {
    Write-Host "`nNote: pg-primary is stopped and pg-replica is now active primary." -ForegroundColor Yellow
    Write-Host "Run '.\tests\run-resilience-tests.ps1 -Restore' or 'docker compose down -v; docker compose up -d' to reset." -ForegroundColor Yellow
}

Write-Host "`nALL RESILIENCE & CONSISTENCY TESTS PASSED!" -ForegroundColor Green
