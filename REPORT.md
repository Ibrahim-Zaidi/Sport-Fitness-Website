# Project Report: Distributed Online Shopping Platform

**Module:** Systems & Network Administration (M1-RSE)  
**Team:** Team 13 (`equipe_13`)  
**Members:**
1. Zaidi Ibrahim Younes
2. Lagraa Wissem
3. Hamzaoui Sarah
4. Menni Yousra
5. Zengaoui Younes Zineddine

---

## 1. Project Overview

The goal of this project is to build and deploy a **distributed online shopping platform** (FitZone) that stays available and keeps data consistent even if an application server or the primary database fails.

To achieve this, we used a **3-tier architecture** orchestrated with Docker Compose on **Red Hat UBI 9** and **Rocky Linux 9** (RHEL-compatible) base images, with PostgreSQL 16 for the replicated database layer.

---

## 2. System Architecture & Network Topology

All containers communicate over an isolated Docker bridge network (`app-network`), and only the required entry points are exposed to the host:

```text
Browser (http://localhost:8081)
   │
   ▼
┌─────────────────────────────────────────┐
│  Tier 1: Frontend (Nginx, Rocky 9)      │  Port 8081:80
│  Stateless UI + /api/* reverse proxy    │
└──────────────────┬──────────────────────┘
                   │
                   ▼
┌─────────────────────────────────────────┐
│  App Load Balancer (Nginx, Rocky 9)     │  Port 8000:80
│  Round-robin + passive health checks    │
└──────────┬──────────────────┬───────────┘
           │                  │
           ▼                  ▼
┌───────────────────┐  ┌───────────────────┐
│ backend-1 (UBI 9) │  │ backend-2 (UBI 9) │  Internal port 3000
│ Node.js / Express │  │ Node.js / Express │
└──────────┬────────┘  └──────────┬────────┘
           │                      │
           └──────────┬───────────┘
                      ▼
┌─────────────────────────────────────────┐
│  DB Proxy: HAProxy (Rocky 9)            │  Port 5000 (SQL), 8404 (Stats)
│  Active primary check every 2s          │
└──────────┬──────────────────┬───────────┘
           │                  │ (backup)
           ▼                  ▼
┌───────────────────┐  ┌───────────────────┐
│ pg-primary (PG16) │──▶ pg-replica (PG16) │  Streaming Replication
│ Read / Write      │  │ Standby / Failover│
└───────────────────┘  └───────────────────┘
```

---

## 3. Role & Configuration of Each Component

### Tier 1 — Frontend (`sport-fitness-frontend`)
- **Base Image:** `rockylinux:9` running Nginx.
- **Role:** Serves the single-page web interface (`index.html`) for login, registration, product catalog with category filtering, shopping cart, and order history.
- **Stateless Design:** Authentication uses JWT tokens stored in the browser (`localStorage`), so the frontend holds no session state.
- **Routing:** `frontend/nginx.conf` forwards all `/api/*` requests to `http://load-balancer/api/`.

### App Load Balancer (`sport-fitness-load-balancer`)
- **Base Image:** `rockylinux:9` running Nginx (`load-balancer/nginx.conf`).
- **Role:** Distributes incoming `/api/*` requests across `backend-1` and `backend-2` using **round-robin**.
- **Health Checks & Failover:** Configured with `max_fails=2 fail_timeout=5s` and `proxy_next_upstream error timeout http_502 http_503 http_504`. If one backend stops responding, Nginx marks it down and immediately retries the request on the healthy instance.

### Tier 2 — Application Servers (`backend-1`, `backend-2`)
- **Base Image:** `registry.access.redhat.com/ubi9/nodejs-20:latest` (Red Hat UBI 9).
- **Role:** Two identical Node.js/Express instances handling:
  - **Authentication (`/api/register`, `/api/login`):** Password hashing with `bcryptjs` and stateless JWT tokens.
  - **Catalog (`/api/products`):** Lists products and live stock levels.
  - **Shared Cart (`/api/cart`):** Stored in PostgreSQL (`cart_items` table) rather than server memory so both `backend-1` and `backend-2` always see the same cart.
  - **Order Processing (`/api/orders`):** Runs inside a database transaction (`BEGIN`/`COMMIT`/`ROLLBACK`) with `FOR UPDATE` row locking, `CHECK (stock >= 0)` constraints, and `idempotency_key` (`order_token UNIQUE`) to prevent duplicate orders.
  - **Observability:** Adds an `X-Served-By` header with the container hostname so clients can see which instance served each request.

### Tier 3 — Replicated Database & HAProxy (`pg-primary`, `pg-replica`, `haproxy-db`)
- **Database (`pg-primary`, `pg-replica`):** PostgreSQL 16 configured with streaming replication (`wal_level=replica`, `hot_standby=on`, and replication slot `replica_slot`). `pg-replica` initializes via `pg_basebackup` and continuously replicates changes from `pg-primary`.
- **DB Proxy (`haproxy-db`):** `rockylinux:9` running HAProxy 2.8 (`backend/shop-db/haproxy/haproxy.cfg`) on port `5000` (with a live stats dashboard on port `8404`).
  - Every 2 seconds, HAProxy runs `pg_primary_check.sh` (`SELECT pg_is_in_recovery()`).
  - Under normal operation, `pg-primary` returns `f` (writable) and receives all queries, while `pg-replica` stays on standby (`backup`).
  - When `pg-primary` fails and `pg-replica` is promoted (`SELECT pg_promote()`), HAProxy detects `pg-replica` is writable and routes all backend traffic to it automatically without restarting the backend servers.

---

## 4. Tests Performed & Results

We automated all four required scenarios in `tests/run-resilience-tests.ps1` and executed them against the running stack:

| Scenario | What Was Tested | Observed Result |
| :--- | :--- | :--- |
| **1. Request Distribution** | Sent 10 sequential requests to `http://localhost:8000/api/products` and inspected `X-Served-By`. | **PASS** — Split evenly (`5` requests to `backend-1`, `5` requests to `backend-2`). |
| **2. App Server Failure** | Stopped `sport-fitness-backend-1` and requested `http://localhost:8081/api/products`. | **PASS** — Platform remained accessible with HTTP `200` via `backend-2`. |
| **3. Primary DB Failover** | Placed baseline Order `#1`, stopped `pg-primary`, promoted `pg-replica` (`SELECT pg_promote()`), and checked HAProxy. | **PASS** — `pg_is_in_recovery` changed from `t` to `f`; HAProxy switched active routing to `pg-replica`. |
| **4. Consistency & Durability** | Checked baseline Order `#1` after failover, placed new idempotent Order `#34` (submitted twice with same key), and inspected stock in `pg-replica`. | **PASS** — Order `#1` survived failover; Order `#34` was created once without duplicates; stock decremented accurately (`50 -> 47` after ordering `1 + 2`); `MIN(stock) = 15` (no negative stock). |

---

## 5. Conclusion

The deployed platform meets all architectural, functional, and high-availability requirements: it scales horizontally across stateless application servers behind an Nginx load balancer, protects data integrity with transactional and idempotent order processing, and survives both application server crashes and primary database failures via HAProxy and PostgreSQL streaming replication.
