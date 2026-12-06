# Application Infrastructure & Load Balancing

This project uses a **3-tier distributed architecture** orchestrated with [docker-compose.yml](docker-compose.yml):

```text
Browser (localhost:8081)
   │
   ▼
[ Frontend: Nginx ]  (serves HTML + proxies /api/*)
   │
   ▼
[ App Load Balancer: Nginx ]  (port 8000)
   ├──▶ [ backend-1 ]  (Node.js / Express)
   └──▶ [ backend-2 ]  (Node.js / Express)
           │
           ▼
[ DB Proxy: HAProxy ]  (port 5000, stats on 8404)
   ├──▶ [ pg-primary ]  (PostgreSQL 16 - Read/Write)
   └──▶ [ pg-replica ]  (PostgreSQL 16 - Standby / Backup)
```

---

## 1. The 3 Tiers
- **Frontend (`sport-fitness-frontend`)**: A stateless Nginx server on port `8081`. It serves the web interface and forwards all `/api/*` requests to the application load balancer.
- **Application Servers (`backend-1`, `backend-2`)**: Two identical Node.js/Express instances. They handle login (JWT), product catalog, cart, and order validation. Neither stores user state in memory—everything is saved in PostgreSQL so any instance can handle any request.
- **Database (`pg-primary`, `pg-replica`)**: Two PostgreSQL 16 containers using streaming replication. `pg-primary` handles writes and replicates data to `pg-replica`.

---

## 2. How the App Load Balancer Works (Nginx)
Defined in [load-balancer/nginx.conf](load-balancer/nginx.conf):
- **Traffic Distribution**: Incoming `/api/*` requests are distributed across `backend-1` and `backend-2` using **round-robin** (taking turns). Each response includes an `X-Served-By` header showing which container handled it.
- **Automatic Failover**: If one backend crashes or stops responding (`max_fails=2 fail_timeout=5s`), `proxy_next_upstream` automatically retries the request on the healthy instance so users stay online.

---

## 3. How HAProxy Works (Database Proxy)
Defined in [backend/shop-db/haproxy/haproxy.cfg](backend/shop-db/haproxy/haproxy.cfg):
- **Why HAProxy?**: Databases use binary TCP connections rather than HTTP, so HAProxy acts as a **Layer-4 TCP proxy** on port `5000` (with a live stats dashboard at `http://localhost:8404`).
- **Active Primary Detection**: Every 2 seconds, HAProxy runs `pg_primary_check.sh` (`SELECT pg_is_in_recovery()`).
  - Under normal conditions, it sends all backend queries to **`pg-primary`**.
  - **`pg-replica`** is marked as `backup`. If `pg-primary` fails and `pg-replica` is promoted (via `failover.sh`), HAProxy detects that `pg-replica` is now writable and automatically routes all backend traffic to it without restarting the app servers.
