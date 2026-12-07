# Load Balancing & Failover — How It Works

**Project:** FitZone distributed shopping platform — Team 13 (`equipe_13`), M1-RSE

This document explains how traffic is distributed and how failures are absorbed in the platform. Every value quoted below comes from the configuration files in this repository:

| Layer | Component | File |
|---|---|---|
| Entry point | Frontend Nginx (static UI + `/api` reverse proxy) | `frontend/nginx.conf` |
| Application load balancer | Nginx upstream over `backend-1` / `backend-2` | `load-balancer/nginx.conf` |
| Application servers | Node.js / Express (stateless) | `backend/src/server.js` |
| Database proxy | HAProxy, TCP mode, primary detection | `backend/shop-db/haproxy/haproxy.cfg`, `pg_primary_check.sh` |
| Database | PostgreSQL 16 primary + streaming replica | `docker-compose.yml`, `backend/shop-db/` |

---

## 1. The big picture

The platform has **two balancing layers with two different jobs**:

1. **The application layer (Nginx) does real load balancing.** It *shares* HTTP requests between two identical, stateless backend servers and steers around one that has failed.
2. **The database layer (HAProxy) does failover routing.** It *does not share* load between the two PostgreSQL servers. It sends every connection to whichever server is currently the **writable primary**, and switches when that changes.

```text
                          Browser
                             │  http://localhost:8081
                             ▼
              ┌──────────────────────────────┐
              │ frontend (Nginx)             │  serves index.html + /images
              │ location /api/ → proxy_pass  │
              └──────────────┬───────────────┘
                             │  http://load-balancer/api/...
                             ▼
              ┌──────────────────────────────┐
              │ load-balancer (Nginx)        │  :8000 on the host
              │ upstream backend_servers     │  round-robin + passive health
              └───────┬──────────────┬───────┘
                      │              │
           ┌──────────▼───┐    ┌─────▼────────┐
           │ backend-1    │    │ backend-2    │   Node.js :3000 (internal only)
           │ X-Served-By  │    │ X-Served-By  │
           └──────────┬───┘    └─────┬────────┘
                      └──────┬───────┘
                             │  TCP haproxy-db:5000
                             ▼
              ┌──────────────────────────────┐
              │ haproxy-db (HAProxy, tcp)    │  :5000 SQL, :8404 stats
              │ external check: is primary?  │
              └───────┬──────────────┬───────┘
                      │ active       │ backup
              ┌───────▼──────┐ ┌─────▼────────┐
              │ pg-primary   │─▶ pg-replica   │  streaming replication (WAL)
              │ read/write   │ │ hot standby  │
              └──────────────┘ └──────────────┘
```

All containers sit on one Docker bridge network (`app-network`). Service names such as `backend-1` and `pg-primary` are resolved by Docker's embedded DNS. The backends publish no host port: the only way in is through the load balancer.

---

## 2. Life of a request

Example: the user clicks **Ajouter au panier** (add to cart).

1. The browser sends `POST /api/cart` with `Authorization: Bearer <JWT>` to the **frontend Nginx** on port 8081.
2. `location /api/` matches and the request is proxied to `http://load-balancer/api/cart`.
3. The **load balancer** picks the next server in its `backend_servers` upstream (round-robin), for example `backend-2:3000`.
4. `backend-2` checks the JWT. No session lookup is needed because the token is self-contained. It then runs the SQL through its `pg` connection pool, which points to `haproxy-db:5000`.
5. **HAProxy** forwards the TCP connection to the server whose health check currently says "writable primary", normally `pg-primary:5432`.
6. The response travels back the same way. On the way out, `backend-2` stamps it with `X-Served-By: <container hostname>`. The UI footer shows that value ("Servi par …"), so you can watch the distribution live.

---

## 3. Layer 1: Frontend Nginx (entry point)

```nginx
location /api/ {
    proxy_pass http://load-balancer/api/;
    proxy_set_header Host $host;
    proxy_set_header X-Real-IP $remote_addr;
    proxy_connect_timeout 3s;
    proxy_read_timeout 10s;
}
```

- **Same origin.** The browser only ever talks to `localhost:8081`, so there is no CORS round-trip and the API address is never exposed to the client.
- **Separation of concerns.** This Nginx serves static files (`index.html`, `/images/*.jpg` with a 7-day cache). Balancing is left to the dedicated load-balancer container, so each tier can be scaled or replaced on its own.
- **Timeouts.** If the load balancer cannot be reached within 3 s, or does not answer within 10 s, the user gets a fast `502`/`504` instead of a request that hangs.

---

## 4. Layer 2: The application load balancer (Nginx)

```nginx
upstream backend_servers {
    server backend-1:3000 max_fails=2 fail_timeout=5s;
    server backend-2:3000 max_fails=2 fail_timeout=5s;
}

server {
    listen 80;
    location / {
        proxy_pass http://backend_servers;
        proxy_next_upstream error timeout http_502 http_503 http_504;
        proxy_next_upstream_tries 2;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_connect_timeout 3s;
        proxy_read_timeout 10s;
    }
}
```

### 4.1 Algorithm: weighted round-robin

No algorithm directive (`least_conn`, `ip_hash`, `hash`) is set, so Nginx uses its default: **weighted round-robin**. Both servers have the default weight of 1, so requests alternate: backend-1, backend-2, backend-1, and so on.

Round-robin fits here because:
- the two backends are identical containers built from the same image, with the same CPU and memory limits;
- requests are short and roughly uniform (small JSON CRUD), so "next server" is as good as "least busy server";
- it needs no state in the balancer and is fully predictable, which makes the distribution easy to demonstrate in tests.

> Note: Nginx counts per worker process (`worker_processes auto`). With several workers, the strict alternation applies inside each worker, so a short sample can look slightly uneven (for example 6/4 instead of 5/5). Over many requests it evens out.

### 4.2 Passive health checks: `max_fails=2 fail_timeout=5s`

Open-source Nginx has no active health-check probes. Instead it **watches real traffic** (passive checks):

- A request to a server that ends in one of the conditions listed in `proxy_next_upstream` (`error`, `timeout`, `http_502/503/504`) counts as a **failure**.
- If a server collects **2 failures within 5 s** (`max_fails=2`, `fail_timeout=5s`), Nginx marks it **unavailable for 5 s** and sends it no traffic.
- When those 5 s are up, Nginx tries the server again with a live request. If it succeeds, the server is back in rotation. If it fails, it is excluded for another 5 s.

So a dead backend causes at most a couple of failed *attempts* before it is taken out, and a recovered backend rejoins on its own within about 5 s, with no manual action.

### 4.3 Transparent retry: `proxy_next_upstream`

```nginx
proxy_next_upstream error timeout http_502 http_503 http_504;
proxy_next_upstream_tries 2;
```

When an attempt fails with one of these conditions, Nginx **replays the same request on the other server** before answering the client:

| Condition | Meaning |
|---|---|
| `error` | Connection refused or reset. This is what happens when a backend container is stopped. |
| `timeout` | No connection within `proxy_connect_timeout` (3 s), or no response within `proxy_read_timeout` (10 s). |
| `http_502/503/504` | The backend answered with a gateway or overload error. |

`proxy_next_upstream_tries 2` caps the total at **2 attempts**, one per server. This stops a request from bouncing around when both servers are unhealthy.

**Result:** when `backend-1` is stopped, a request routed to it gets "connection refused" straight away. Nginx retries it on `backend-2` and the user still gets `200 OK`. That is exactly what test #2 of `tests/run-resilience-tests.ps1` checks.

### 4.4 Retries and non-idempotent requests (POST)

By default, Nginx **does not replay** a `POST`, `PATCH` or `LOCK` on another server **once the request has been sent** to the first one. It cannot know whether the first server already acted on it. (Changing that takes the `non_idempotent` flag, which we deliberately leave off.)

- **Connection refused (server down):** nothing was sent, so even a `POST /api/orders` is safely retried on the other server.
- **Timeout after sending:** the `POST` is **not** replayed, and the client gets an error. The order may or may not have been committed.

The application closes that gap with **idempotency keys**:

- The UI generates `idempotency_key = crypto.randomUUID()` once per checkout attempt and **reuses the same key** if the user clicks "Confirmer" again after an error.
- The backend stores it in `orders.order_token`, which has a `UNIQUE` constraint. Inside the transaction it first looks for an existing order with that token and, if it finds one, returns it instead of creating a second.
- Stock is decremented in the same transaction, under `SELECT … FOR UPDATE OF p`, so retries and concurrent orders can never oversell.

The load balancer gives **availability** and the idempotency key gives **exactly-once order creation**. Together, a retry is always safe.

### 4.5 Why no sticky sessions are needed

Round-robin only works if **any backend can serve any request**. The backends are fully stateless:

| State | Where it lives | Why it is safe to balance |
|---|---|---|
| Authentication | JWT in the browser's `localStorage`, signed with the shared `JWT_SECRET` | Every backend can verify every token on its own. |
| Shopping cart | `cart_items` table in PostgreSQL | Two consecutive requests can land on different servers and see the same cart. |
| Orders and stock | PostgreSQL (`orders`, `order_items`, `products`) | One source of truth behind HAProxy. |

Nothing is held in a backend's memory between requests, so no `ip_hash` or session affinity is needed. A backend can be killed at any moment without losing user state.

### 4.6 Forwarded headers

`X-Real-IP`, `X-Forwarded-For` and `X-Forwarded-Proto` pass on the original client IP and scheme, so backend logs show the real caller instead of the load balancer's container IP. `Host` is kept for virtual-host-aware logic.

### 4.7 Observability: `X-Served-By`

```js
app.use((req, res, next) => {
    res.setHeader("X-Served-By", os.hostname());
    next();
});
```

Inside Docker, `os.hostname()` is the container's short ID, so each backend answers with a different value. That gives a cheap way to **see** load balancing:

```powershell
1..10 | % { (curl.exe -sI http://localhost:8000/api/products | Select-String "X-Served-By").Line }
```

The web UI also shows the last value in its footer. Refresh a few pages and you can watch it alternate.

---

## 5. Layer 3: The database proxy (HAProxy)

```haproxy
global
    external-check
    insecure-fork-wanted
    maxconn 200

defaults
    mode tcp
    timeout connect 3s
    timeout client  1h
    timeout server  1h
    timeout check   3s
    retries 2
    option redispatch

listen postgres_primary
    bind *:5000
    option external-check
    external-check command /usr/local/bin/pg_primary_check.sh
    default-server inter 2s fall 2 rise 1 on-marked-down shutdown-sessions
    server pg-primary pg-primary:5432 check
    server pg-replica pg-replica:5432 check backup

listen stats
    mode http
    bind *:8404
    stats enable
    stats uri /
    stats refresh 2s
```

### 5.1 Why a proxy in front of PostgreSQL?

The backends connect to **one stable address**, `haproxy-db:5000`, and never to a specific database server. When the primary changes, nothing in the application has to be reconfigured or restarted, because HAProxy simply starts routing to the new primary.

### 5.2 `mode tcp`

PostgreSQL speaks its own binary protocol, not HTTP, so HAProxy works at layer 4: it forwards raw TCP streams without reading SQL. That makes it protocol-agnostic and cheap.

### 5.3 Detecting the primary: the external check

A plain TCP check is not enough. A **standby replica also accepts connections**, but it is read-only, so a write sent there would fail. HAProxy therefore runs a script that asks each server what role it has:

```sh
# pg_primary_check.sh
R=$(PGPASSWORD=admin_pass PGCONNECT_TIMEOUT=2 psql -h "$H" -p "$P" -U postgres -d shop \
      -Atc "SELECT pg_is_in_recovery()" 2>/dev/null)
[ "$R" = "f" ]      # exit 0 (healthy) only on a writable primary
```

| Server state | `pg_is_in_recovery()` | Check result | HAProxy status |
|---|---|---|---|
| Primary, running | `f` | exit 0 | **UP** |
| Standby (replica in recovery) | `t` | exit 1 | DOWN |
| Container stopped or unreachable | *(no answer, 2 s timeout)* | exit 1 | DOWN |
| Replica after `pg_promote()` | `f` | exit 0 | **UP** |

`global external-check` and `insecure-fork-wanted` are the directives HAProxy 2.x requires before it will fork an external program for checks.

### 5.4 Check timing: `inter 2s fall 2 rise 1`

- `inter 2s`: every server is checked every 2 seconds.
- `fall 2`: a server is marked **DOWN** after **2 failed checks in a row**, so about 4 s after a crash. Requiring two failures prevents flapping on a single slow answer.
- `rise 1`: a server is marked **UP** after **1 successful check**, so a newly promoted primary is used within about 2 s.
- `timeout check 3s`: a check that hangs counts as a failure.

### 5.5 Active/backup instead of balancing

`pg-replica` is declared `backup`. HAProxy only sends traffic to a backup server **when every non-backup server is DOWN**. Combined with the "writable primary" check:

- **Normal operation:** `pg-primary` is UP and the replica is DOWN (it is in recovery), so all traffic goes to `pg-primary`.
- **After a primary crash and a promotion:** `pg-primary` is DOWN and the replica is UP, so all traffic goes to `pg-replica`.

There is **never more than one write target**, which is what keeps the data consistent.

### 5.6 Cleaning up old connections: `on-marked-down shutdown-sessions`

The Node.js `pg.Pool` keeps database connections open for a long time (hence `timeout client/server 1h`). Without extra handling, pooled connections to a dead primary could stay half-open. With `shutdown-sessions`, as soon as a server is marked DOWN HAProxy **closes every session it was carrying**. The pool sees the errors, which the `pool.on("error")` handler logs, throws those connections away and opens new ones. Those new connections go through HAProxy to the new primary.

### 5.7 `retries 2` and `option redispatch`

If a *new* connection to the chosen server fails, HAProxy retries it up to 2 times. `redispatch` lets the last retry go to a different eligible server instead of insisting on the failed one.

### 5.8 Statistics dashboard

`http://localhost:8404` shows the live state (UP/DOWN, sessions, check results) of both PostgreSQL servers, refreshed every 2 s. The test script reads the CSV view (`/;csv`) to confirm the switch-over.

---

## 6. Replication: what makes database failover possible

- `pg-primary` runs with `wal_level=replica`, `max_wal_senders=10` and `max_replication_slots=10`. On first start, `primary/init.sh` creates a `replicator` role and a physical replication slot called `replica_slot`.
- `pg-replica`, on first start (empty data directory), runs `pg_basebackup -R -X stream -S replica_slot` to clone the primary. It then starts as a **hot standby** that continuously replays the primary's WAL stream.
- The replication slot makes the primary keep WAL until the replica has consumed it, so the standby cannot fall behind for good after a short outage.

Because the replica already holds a near-real-time copy, promoting it loses at most the transactions committed in the last moment before the crash (asynchronous replication).

---

## 7. Failure scenarios, step by step

### 7.1 An application server dies

| Time | Event |
|---|---|
| t0 | `docker stop sport-fitness-backend-1` |
| t0 + ε | The next request sent to backend-1 gets *connection refused* (`error`), and Nginx retries it on backend-2. **The client sees 200.** |
| after 2 failures in 5 s | backend-1 is marked unavailable, and **all** traffic goes to backend-2 with no retries needed. |
| every 5 s | Nginx tries backend-1 again with one live request. |
| backend-1 restarts | Its first successful request puts it back in round-robin. |

**User impact:** none. Possibly a few milliseconds of added latency on the retried requests.

### 7.2 The primary database dies

| Time | Event |
|---|---|
| t0 | `pg-primary` crashes (`docker stop pg-primary`). |
| ≈ t0 + 4 s | HAProxy's check fails twice (`fall 2`), so pg-primary is DOWN and its sessions are shut down. |
| meanwhile | `pg-replica` is still a standby, so its check also fails. **No write target exists**, and API calls that touch the database return 500. |
| t1 | An operator runs `pg_promote()` on pg-replica (`backend/shop-db/failover.sh pg-primary pg-replica`). |
| ≈ t1 + 2 s | The check sees `pg_is_in_recovery() = f` and marks pg-replica UP (`rise 1`). As a backup with no active server left, it receives **all** traffic. |
| after | The pools reconnect through HAProxy and the app is fully writable again. Existing orders, carts and stock are present because they were replicated. |

**User impact:** writes are unavailable for (detection time + time until promotion). Promotion is **manual by design**. HAProxy only routes and never decides on its own who should be primary, which avoids an accidental split-brain.

### 7.3 Bringing the old primary back

The old primary must **not** simply be restarted as a primary. It would pass the check too, and since it is the non-backup server HAProxy would prefer it, sending writes to a now-outdated database. It has to be rebuilt as a standby of the new primary (`backend/shop-db/rejoin.sh`), or the whole stack reset (`docker compose down -v && docker compose up -d`, which is what the test script's `-Restore` flag does).

---

## 8. Verifying it yourself

```powershell
# Start everything
docker compose up -d --build

# 1. See round-robin: the X-Served-By value alternates between two container IDs
1..10 | % { (curl.exe -sI http://localhost:8000/api/products | Select-String "X-Served-By").Line }

# 2. Kill an app server; the API stays up
docker stop sport-fitness-backend-1
curl.exe -s -o NUL -w "%{http_code}`n" http://localhost:8081/api/products   # → 200
docker start sport-fitness-backend-1

# 3. Watch HAProxy
start http://localhost:8404

# 4. Full automated scenario (distribution, app failure, DB failover, consistency, idempotency)
powershell -ExecutionPolicy Bypass -File .\tests\run-resilience-tests.ps1 -Restore
```

The test suite checks that:
1. 10 requests are spread over **at least 2** distinct backends;
2. with `backend-1` stopped, the frontend still returns **HTTP 200**;
3. an order placed before the DB failover **survives** the switch;
4. after promotion, HAProxy marks `pg-primary` DOWN and `pg-replica` UP;
5. a new order can be written on the promoted replica, and **resending it with the same idempotency key returns the same order id**;
6. stock is decremented exactly (no lost or double decrements) and never goes negative.

---

## 9. Configuration knobs at a glance

| Setting | Where | Value | Effect |
|---|---|---|---|
| Algorithm | `load-balancer/nginx.conf` | round-robin (default) | Even distribution over identical backends |
| `max_fails` / `fail_timeout` | same | 2 / 5 s | Remove a backend after 2 failures in 5 s, retry it after 5 s |
| `proxy_next_upstream` | same | error, timeout, 502, 503, 504 | Which failures trigger a transparent retry |
| `proxy_next_upstream_tries` | same | 2 | At most one retry (one attempt per backend) |
| `proxy_connect_timeout` / `proxy_read_timeout` | LB and frontend | 3 s / 10 s | How long before an attempt counts as timed out |
| `inter` / `fall` / `rise` | `haproxy.cfg` | 2 s / 2 / 1 | DB failure detected in about 4 s, recovery in about 2 s |
| `backup` | same | on `pg-replica` | Replica is only used when the primary is DOWN |
| `on-marked-down shutdown-sessions` | same | on | Forces pools to reconnect to the new primary |
| `timeout client/server` | same | 1 h | Allows long-lived pooled DB connections |

---

## 10. Known limitations and possible improvements

| Limitation | Why it matters | Possible improvement |
|---|---|---|
| The frontend Nginx and the load balancer are single instances | Each is a single point of failure | Run two of each behind a virtual IP with **keepalived (VRRP)** |
| Passive health checks only | A backend that hangs (accepts connections but never answers) costs each affected request up to 10 s before the retry | Active HTTP checks (HAProxy `option httpchk GET /`, or NGINX Plus `health_check`) |
| Upstream hostnames are resolved when Nginx starts | If a backend container is recreated with a new IP, Nginx keeps the old one until it reloads | Use `resolver 127.0.0.11 valid=10s;` with a variable `proxy_pass`, or reload Nginx on redeploy |
| No keep-alive to upstreams | A new TCP connection for every proxied request | `keepalive 32;` in the upstream plus `proxy_http_version 1.1; proxy_set_header Connection "";` |
| DB promotion is manual | Writes are unavailable until an operator steps in | Automatic failover with **Patroni** or **repmgr**, plus fencing of the old primary |
| The replica serves no reads | Half of the DB capacity sits idle | A second HAProxy listener (for example `:5001`) for read-only queries to a healthy standby |
| Asynchronous replication | The last transactions before a crash can be lost | `synchronous_commit` with `synchronous_standby_names` (costs write latency) |
| Two requests with the same idempotency key sent **at the same time** to two backends | Both pass the "already exists?" check; the second then hits the `UNIQUE` constraint and gets a 500 instead of the existing order (no duplicate is ever created) | Catch the unique-violation error (`23505`) and return the existing order, or use `INSERT … ON CONFLICT (order_token) DO NOTHING` |
| DB password hard-coded in `pg_primary_check.sh` | A credential baked into the image | Pass it as an environment variable or Docker secret, with a dedicated read-only monitoring role |

---

## 11. Summary

- **Nginx** spreads API traffic **round-robin** over two **stateless** Node.js servers. It drops a failing server after **2 errors in 5 s** and **transparently retries** the failed request on the other server, so losing one app server is invisible to users.
- **Statelessness** (JWT auth, cart and orders in PostgreSQL) is what lets any request go to any server without sticky sessions.
- **HAProxy** gives the backends one stable database address. Its **external check** (`pg_is_in_recovery()`) keeps exactly one writable target, and it switches to the **promoted replica** within about 2 s, closing old connections so the pools reconnect.
- **Idempotency keys** and **row locks** make retries across this distributed path safe: no duplicate orders, and no overselling.
