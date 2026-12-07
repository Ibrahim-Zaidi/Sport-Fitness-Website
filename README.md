# Distributed Online Shopping Platform — Team 13 (`equipe_13`)

**Module:** Systems & Network Administration (M1-RSE)  
**Team:** Team 13 (`equipe_13`)  
**Team Members (5):**
1. Zaidi Ibrahim Younes
2. Lagraa Wissem
3. Hamzaoui Sarah
4. Menni Yousra
5. Zengaoui Younes Zineddine

---

## Architecture Overview

A 3-tier distributed e-commerce platform orchestrated with Docker Compose using Red Hat UBI 9 / Rocky Linux 9 base images:

- **Frontend (`sport-fitness-frontend`)**: Stateless Nginx web server (port `8081`) serving the web UI and proxying `/api/*` requests to the load balancer.
- **App Load Balancer (`sport-fitness-load-balancer`)**: Nginx reverse proxy (port `8000`) distributing `/api/*` traffic across backend instances with passive health checks and automatic retry (`proxy_next_upstream`).
- **Application Servers (`backend-1`, `backend-2`)**: Two stateless Node.js / Express instances (Red Hat UBI 9) handling authentication (JWT), product catalog, shopping cart, and transactional/idempotent order processing.
- **Database & DB Proxy (`pg-primary`, `pg-replica`, `haproxy-db`)**: PostgreSQL 16 primary/replica streaming replication behind HAProxy (port `5000`, stats dashboard at `8404`), automatically routing queries to the active writable primary.

---

## Quick Start

```powershell
docker compose up -d --build
```

- **Frontend:** `http://localhost:8081`
- **App Load Balancer:** `http://localhost:8000`
- **HAProxy DB Stats:** `http://localhost:8404`
- **PostgreSQL Primary / Replica:** `localhost:5434` / `localhost:5433`

---

## Resilience & Failover Tests

Run the automated test suite (verifies load distribution, app-server failure, DB primary failover, and post-failover order/stock consistency):

```powershell
powershell -ExecutionPolicy Bypass -File .\tests\run-resilience-tests.ps1 -Restore
```

For a detailed explanation of the load balancing and failover design (Nginx round-robin, passive health checks, retries, HAProxy primary detection), see [LOAD_BALANCING.md](LOAD_BALANCING.md).
