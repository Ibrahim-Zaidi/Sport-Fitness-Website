param(
    [switch]$Restore,          # wipe everything and start a fresh stack at the end (docker compose down -v / up -d)
    [switch]$SkipFunctional    # skip section A (API functional tests)
)
# Automated test suite: functional API, load balancing, DB failover, rejoin and failback.
# Prerequisite: the stack is running (docker compose up -d --build). See TESTING.md.

$ErrorActionPreference = "Stop"
$base = "http://localhost:8081/api"
$script:passed = 0

function Assert-True($Condition, $Message) {
    if (-not $Condition) {
        Write-Host "[FAIL] $Message" -ForegroundColor Red
        Write-Host "`n$script:passed checks passed before this failure." -ForegroundColor Yellow
        exit 1
    }
    $script:passed++
    Write-Host "[PASS] $Message" -ForegroundColor Green
}
function Section($Title) { Write-Host "`n=== $Title ===" -ForegroundColor Cyan }

# Run SQL on one node; returns trimmed text or $null if the node is not reachable
function Invoke-Sql($Node, $Sql) {
    $ErrorActionPreference = "Continue"
    $out = docker exec -u postgres $Node psql -d shop -Atc $Sql 2>$null
    if ($LASTEXITCODE -eq 0 -and $null -ne $out) { return ("$out").Trim() }
    return $null
}
# Poll a condition every 2 s until it is true or the timeout expires
function Wait-Until([scriptblock]$Condition, [int]$Seconds = 60) {
    $deadline = (Get-Date).AddSeconds($Seconds)
    while ((Get-Date) -lt $deadline) {
        try { if (& $Condition) { return $true } } catch {}
        Start-Sleep -Seconds 2
    }
    return $false
}
function Wait-HAProxy($UpNode, $DownNode) {
    Wait-Until {
        $csv = (Invoke-WebRequest -Uri "http://localhost:8404/;csv" -UseBasicParsing).Content
        ($csv -match "postgres_primary,$UpNode,.*?,UP,") -and ($csv -match "postgres_primary,$DownNode,.*?,DOWN,")
    } 30
}
# HTTP status code of an API call (does not throw on 4xx/5xx)
function Get-Status($Method, $Path, $Body = $null, $Token = $null) {
    $p = @{ Method = $Method; Uri = "$base$Path"; UseBasicParsing = $true; ContentType = "application/json"; Headers = @{} }
    if ($Token) { $p.Headers.Authorization = "Bearer $Token" }
    if ($null -ne $Body) { $p.Body = ($Body | ConvertTo-Json) }
    try { return [int](Invoke-WebRequest @p).StatusCode } catch { return [int]$_.Exception.Response.StatusCode }
}
# API call that retries for a while: right after a DB switch the first requests can fail
function Invoke-Api($Method, $Path, $Body = $null) {
    $p = @{ Method = $Method; Uri = "$base$Path"; Headers = $script:hdr; ContentType = "application/json" }
    if ($null -ne $Body) { $p.Body = ($Body | ConvertTo-Json) }
    for ($i = 0; $i -lt 10; $i++) {
        try { return Invoke-RestMethod @p } catch { if ($i -eq 9) { throw }; Start-Sleep -Seconds 2 }
    }
}
function New-Order($ProductId, $Quantity, $Key = [guid]::NewGuid().ToString()) {
    Invoke-Api Post "/cart" @{ product_id = $ProductId; quantity = $Quantity } | Out-Null
    return Invoke-Api Post "/orders" @{ idempotency_key = $Key }
}
function Get-Role($Node) { Invoke-Sql $Node "SELECT CASE WHEN pg_is_in_recovery() THEN 'standby' ELSE 'primary' END" }

# ---------------------------------------------------------------------------------------------
Section "0. Pre-flight: cluster topology"
$r1 = Get-Role "pg-primary"; $r2 = Get-Role "pg-replica"
Write-Host "  pg-primary: $r1 | pg-replica: $r2"
if ($r1 -eq "primary" -and $r2 -eq "primary") {
    Write-Host "  SPLIT BRAIN: both nodes are primaries. Repair with backend/shop-db/rejoin.sh <stale-node> --force (see TESTING.md)." -ForegroundColor Red
}
Assert-True ($r1 -eq "primary" -and $r2 -eq "standby") "Starting topology is pg-primary = primary, pg-replica = standby"
$stream = Invoke-Sql "pg-primary" "SELECT count(*) FROM pg_stat_replication WHERE state = 'streaming'"
Assert-True ($stream -eq "1") "pg-primary streams WAL to 1 standby"

# Test user shared by all sections
$user = "resilience_" + (Get-Random)
$pw = "Password123!"
Assert-True ((Get-Status Post "/register" @{ username = $user; email = "$user@example.com"; password = $pw }) -eq 201) "Register a new user -> 201"
$login = Invoke-RestMethod -Method Post -Uri "$base/login" -ContentType "application/json" -Body (@{ username = $user; password = $pw } | ConvertTo-Json)
$script:hdr = @{ Authorization = "Bearer $($login.token)" }
Assert-True ([bool]$login.token) "Login returns a JWT"

# ---------------------------------------------------------------------------------------------
if (-not $SkipFunctional) {
    Section "A. Functional API"
    $products = Invoke-RestMethod -Uri "$base/products"
    Assert-True ($products.Count -ge 10) "GET /products returns the catalogue ($($products.Count) products)"
    Assert-True ((Get-Status Post "/register" @{ username = $user; email = "x$user@example.com"; password = $pw }) -eq 409) "Duplicate username -> 409"
    Assert-True ((Get-Status Post "/register" @{ username = "s$user"; email = "s$user@example.com"; password = "short" }) -eq 400) "Password under 8 characters -> 400"
    Assert-True ((Get-Status Post "/login" @{ username = $user; password = "wrong-password" }) -eq 401) "Wrong password -> 401"
    Assert-True ((Get-Status Get "/cart") -eq 401) "Cart without token -> 401"
    Assert-True ((Get-Status Get "/cart" $null "not.a.valid.jwt") -eq 403) "Cart with invalid token -> 403"
    Assert-True ((Get-Status Post "/cart" @{ product_id = 1; quantity = 0 } $login.token) -eq 400) "Add quantity 0 -> 400"
    Assert-True ((Get-Status Post "/cart" @{ product_id = 99999; quantity = 1 } $login.token) -eq 404) "Add unknown product -> 404"
    $p = $products[0]
    Assert-True ((Get-Status Post "/cart" @{ product_id = $p.id; quantity = ([int]$p.stock + 1) } $login.token) -eq 400) "Add more than stock -> 400 (no overselling)"
    Assert-True ((Get-Status Post "/orders" @{ idempotency_key = [guid]::NewGuid().ToString() } $login.token) -eq 400) "Order with empty cart -> 400"
    Invoke-Api Post "/cart" @{ product_id = $p.id; quantity = 2 } | Out-Null
    $cart = Invoke-Api Get "/cart"
    Assert-True ($cart.items.Count -eq 1 -and $cart.total -eq 2 * $p.price) "Cart holds the item with correct total ($($cart.total))"
    Invoke-Api Delete "/cart/$($p.id)" | Out-Null
    Assert-True ((Invoke-Api Get "/cart").items.Count -eq 0) "Remove item -> cart empty"
}

# ---------------------------------------------------------------------------------------------
Section "B. Load balancing across application servers"
$servedBy = 1..10 | ForEach-Object { (curl.exe -sI http://localhost:8000/api/products | Select-String "X-Served-By").Line.Trim() }
$dist = $servedBy | Group-Object
$dist | ForEach-Object { Write-Host "  $($_.Name) -> $($_.Count) requests" }
Assert-True ($dist.Count -ge 2) "10 requests distributed across $($dist.Count) backend instances"

docker stop sport-fitness-backend-1 | Out-Null
try {
    $codes = 1..6 | ForEach-Object { curl.exe -s -o NUL -w "%{http_code}" http://localhost:8081/api/products }
    Assert-True (@($codes | Where-Object { $_ -ne "200" }).Count -eq 0) "With backend-1 stopped, 6/6 requests still return 200"
} finally {
    docker start sport-fitness-backend-1 | Out-Null
}
$back = Wait-Until { (1..6 | ForEach-Object { (curl.exe -sI http://localhost:8000/api/products | Select-String "X-Served-By").Line } | Group-Object).Count -ge 2 } 30
Assert-True $back "backend-1 rejoined the rotation after restart"

# ---------------------------------------------------------------------------------------------
Section "C. Database failover (pg-primary down, pg-replica promoted)"
$products = Invoke-Api Get "/products"
$target = $products[0]
$stock0 = [int]$target.stock
$order1 = New-Order $target.id 1
Assert-True ($order1.id -gt 0) "Baseline order #$($order1.id) written on pg-primary"
Assert-True (Wait-Until { (Invoke-Sql "pg-replica" "SELECT count(*) FROM orders WHERE id = $($order1.id)") -eq "1" } 15) "Order #$($order1.id) streamed to pg-replica"

docker stop pg-primary | Out-Null
Assert-True (Wait-Until { (Get-Role "pg-replica") -eq "primary" } 30) "pg-replica auto-promoted to writable primary"
Assert-True (Wait-HAProxy "pg-replica" "pg-primary") "HAProxy routes to pg-replica (pg-primary DOWN)"

$orders = Invoke-Api Get "/orders"
Assert-True (@($orders | Where-Object { $_.id -eq $order1.id }).Count -eq 1) "Order #$($order1.id) survived the failover"
$key = [guid]::NewGuid().ToString()
$order2 = New-Order $target.id 2 $key
$order2dup = Invoke-Api Post "/orders" @{ idempotency_key = $key }
Assert-True ($order2.id -eq $order2dup.id) "Order #$($order2.id) written on pg-replica; replay with same key returns the same order"
$stock2 = [int](Invoke-Sql "pg-replica" "SELECT stock FROM products WHERE id = $($target.id)")
Assert-True ($stock2 -eq $stock0 - 3) "Stock decremented exactly ($stock0 -> $stock2 after 1 + 2)"

# ---------------------------------------------------------------------------------------------
Section "D. Old primary rejoins and catches up"
docker start pg-primary | Out-Null
Assert-True (Wait-Until { (Get-Role "pg-primary") -eq "standby" } 90) "pg-primary restarted as a STANDBY (no split brain)"
Assert-True ((Get-Role "pg-replica") -eq "primary") "pg-replica is still the only primary"
Assert-True ((Invoke-Sql "pg-primary" "SELECT count(*) FROM orders WHERE id = $($order2.id)") -eq "1") "Order #$($order2.id), written during the failover, is now on pg-primary"
Assert-True ((Invoke-Sql "pg-primary" "SELECT stock FROM products WHERE id = $($target.id)") -eq "$stock2") "pg-primary has the post-failover stock ($stock2)"
Assert-True (Wait-Until { (Invoke-Sql "pg-replica" "SELECT count(*) FROM pg_stat_replication WHERE state = 'streaming'") -eq "1" } 20) "pg-replica streams WAL to pg-primary"
$order3 = New-Order $target.id 1
Assert-True (Wait-Until { (Invoke-Sql "pg-primary" "SELECT count(*) FROM orders WHERE id = $($order3.id)") -eq "1" } 15) "New order #$($order3.id) replicates live to pg-primary"
Assert-True (Wait-HAProxy "pg-replica" "pg-primary") "HAProxy keeps routing to pg-replica only (standby pg-primary stays DOWN)"

# ---------------------------------------------------------------------------------------------
Section "E. Failback (pg-primary becomes primary again)"
docker stop pg-replica | Out-Null
Assert-True (Wait-Until { (Get-Role "pg-primary") -eq "primary" } 30) "pg-primary auto-promoted back to primary"
Assert-True (Wait-HAProxy "pg-primary" "pg-replica") "HAProxy routes to pg-primary again"
Assert-True ((Invoke-Sql "pg-primary" "SELECT count(*) FROM orders WHERE id IN ($($order1.id), $($order2.id), $($order3.id))") -eq "3") "All orders from every phase are on pg-primary"
$order4 = New-Order $target.id 1
Assert-True ($order4.id -gt 0) "Order #$($order4.id) written on pg-primary after failback"

docker start pg-replica | Out-Null
Assert-True (Wait-Until { (Get-Role "pg-replica") -eq "standby" } 90) "pg-replica rejoined as STANDBY"
Assert-True (Wait-Until { (Invoke-Sql "pg-replica" "SELECT count(*) FROM orders WHERE id = $($order4.id)") -eq "1" } 15) "Order #$($order4.id) replicated to pg-replica"
$s1 = Invoke-Sql "pg-primary" "SELECT string_agg(id || ':' || stock, ',' ORDER BY id) FROM products"
$s2 = Invoke-Sql "pg-replica" "SELECT string_agg(id || ':' || stock, ',' ORDER BY id) FROM products"
Assert-True ($s1 -eq $s2) "Stock is identical on both nodes"
Assert-True ([int](Invoke-Sql "pg-primary" "SELECT MIN(stock) FROM products") -ge 0) "No negative stock"
Assert-True ((Get-Role "pg-primary") -eq "primary" -and (Get-Role "pg-replica") -eq "standby") "Cluster is back to its original topology"

# ---------------------------------------------------------------------------------------------
if ($Restore) {
    Section "Restoring a fresh stack"
    docker compose down -v | Out-Null
    docker compose up -d | Out-Null
    Write-Host "Fresh stack started (all data reset)." -ForegroundColor Yellow
}
Write-Host "`nALL $script:passed CHECKS PASSED" -ForegroundColor Green
