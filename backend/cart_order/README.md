# Cart and Orders Backend (Local Development)

This is Person 3's independent Cart and Orders backend module.

It currently uses:
- Flask for HTTP routes.
- JSON for frontend/backend data exchange.
- An in-memory fake repository instead of PostgreSQL.
- Temporary demo authentication instead of Person 2's real authentication.

No database server or Docker is required for this first version.

## 1. Requirements

Install Python 3.10 or newer.

Open a terminal in this project folder and run:

```bash
python -m venv .venv
```

Windows Command Prompt:

```bat
.venv\Scripts\activate
```

Windows PowerShell:

```powershell
.venv\Scripts\Activate.ps1
```

Install dependencies:

```bash
python -m pip install -r requirements.txt
```

## 2. Start the backend

```bash
python run.py
```

The server runs at:

`http://127.0.0.1:5000`

Health check:

`GET http://127.0.0.1:5000/api/health`

## 3. Temporary authentication

For local testing only, use this header:

```http
Authorization: Bearer demo-token-3
```

The demo token represents user ID 3. This is NOT production authentication.
During integration, replace `app/auth.py` with Person 2's real token verification.

## 4. Create an order

Send:

`POST http://127.0.0.1:5000/api/orders`

Headers:

```http
Content-Type: application/json
Authorization: Bearer demo-token-3
```

JSON body:

```json
{
  "items": [
    {"product_id": 1, "quantity": 2},
    {"product_id": 5, "quantity": 1}
  ],
  "order_token": "550e8400-e29b-41d4-a716-446655440000"
}
```

Fake products:
- ID 1: Football, 2500.00, stock 10
- ID 2: Basketball, 3000.00, stock 8
- ID 5: Yoga Mat, 2000.00, stock 15

The `order_token` must be a UUID. The frontend must reuse the same token when retrying the same checkout attempt.

You may alternatively send the UUID in the `Idempotency-Key` header.

## 5. Retrieve order history

`GET http://127.0.0.1:5000/api/orders`

Use the same Authorization header.

## 6. Retrieve one order

`GET http://127.0.0.1:5000/api/orders/1`

Use the same Authorization header. A user can only retrieve their own orders.

## 7. Run automated tests

Stop the server if it is running, then run:

```bash
python -m pytest -v
```

The tests cover:
- Successful order creation.
- Insufficient stock.
- No partial order when checkout fails.
- Duplicate checkout prevention.
- Order history.
- Authentication requirement.
- Invalid quantity rejection.

## 8. Project structure

```text
app/
  __init__.py
  config.py
  auth.py
  errors.py
  validators.py
  routes/
    orders.py
  services/
    order_service.py
  repositories/
    memory_repository.py
tests/
  test_orders.py
run.py
requirements.txt
```

### Responsibilities

- `routes/orders.py`: HTTP input and JSON output.
- `validators.py`: validates incoming checkout data.
- `services/order_service.py`: order-processing rules.
- `repositories/memory_repository.py`: fake data access and simulated transactions.
- `auth.py`: temporary demo authentication.
- `config.py`: settings.
- `tests/test_orders.py`: automated tests.

## 9. Integration plan

When the team code is available:

1. Replace the demo authentication in `app/auth.py` with Person 2's token verification.
2. Agree the checkout JSON and response JSON with Person 1. If their format differs, adapt `routes/orders.py` and `validators.py`.
3. Create a PostgreSQL repository implementing the same operations as `MemoryRepository`.
4. Use the real schema and database connection settings from Person 4.
5. Register this blueprint with the team's main Flask application.
6. Test with the full system.

The order-processing logic should remain in `services/order_service.py`; it should not need to know whether data comes from fake memory storage or PostgreSQL.
