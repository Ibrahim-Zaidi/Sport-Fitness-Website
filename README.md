# Sport & Fitness Backend

The backend API for a sport and fitness marketplace. It serves products and categories, and handles user registration and login.

Built with Node.js, Express and PostgreSQL.

## Requirements

- Node.js 18 or newer
- Docker Desktop (runs the database)
- Git Bash on Windows, or any terminal on macOS/Linux

## Getting started

**1. Install the dependencies**

```bash
npm install
```

**2. Create your `.env` file**

```bash
cp .env.example .env
```

Then open `.env` and set `JWT_SECRET` to any long random string.

**3. Start the database**

```bash
./DATABASE_/start-db.sh
```

This starts PostgreSQL in Docker, creates the tables and fills them with sample products.
It uses port 5432. If that port is already taken on your machine, it uses 5434 instead and updates `DB_PORT` in your `.env` for you.

**4. Start the server**

```bash
npm run dev
```

The API is now running at http://localhost:3000.

## API endpoints

| Method | URL                   | What it does                         | Login needed |
|--------|-----------------------|--------------------------------------|--------------|
| GET    | `/`                   | Welcome message                      | No           |
| GET    | `/api/products`       | List all products                    | No           |
| GET    | `/api/products/:id`   | Get one product                      | No           |
| GET    | `/api/categories`     | List all categories                  | No           |
| POST   | `/api/users/register` | Create an account                    | No           |
| POST   | `/api/users/login`    | Log in and get a token               | No           |
| GET    | `/api/users/me`       | Get the logged-in user's details     | Yes          |

### Examples

Register:

```bash
curl -X POST http://localhost:3000/api/users/register \
  -H "Content-Type: application/json" \
  -d '{"username":"john","email":"john@example.com","password":"password123"}'
```

Log in (returns a token):

```bash
curl -X POST http://localhost:3000/api/users/login \
  -H "Content-Type: application/json" \
  -d '{"email":"john@example.com","password":"password123"}'
```

Use the token on protected routes:

```bash
curl http://localhost:3000/api/users/me \
  -H "Authorization: Bearer YOUR_TOKEN"
```

Passwords must be at least 8 characters. Tokens expire after 1 hour.

## Project structure

```
src/
  server.js             Starts the app and connects to the database
  config/database.js    Database connection settings
  middleware/auth.js    Checks the login token on protected routes
  routes/users.js       Register, login, current user
  routes/products.js    Products and categories

DATABASE_/
  docker-compose.yml    The database setup (main database + backup copy)
  schema.sql            Creates the tables
  seed.sql              Sample categories and products
  start-db.sh           Starts the database (use this one)
  failover.sh           Switches to the backup database if the main one goes down
  rejoin.sh             Brings a stopped database back as the backup copy
```

## About the database

There are two PostgreSQL databases:

- **Main database** (`pg-primary`): the app reads and writes here. Port 5432, or 5434 if 5432 is busy.
- **Backup copy** (`pg-replica`): a live, read-only copy of the main database. Port 5433.

Tables: `users`, `categories`, `products`, `orders`, `order_items`.

### Useful commands

Stop the database (your data is kept):

```bash
docker compose -p shop-db -f DATABASE_/docker-compose.yml down
```

Reset the database to the sample data (deletes everything):

```bash
docker compose -p shop-db -f DATABASE_/docker-compose.yml down -v
./DATABASE_/start-db.sh
```

Simulate the main database crashing and switch to the backup:

```bash
cd DATABASE_
./failover.sh pg-primary pg-replica
```

Note: always use the project name `shop-db` (the `-p shop-db` part). The `rejoin.sh` script depends on it.

## Environment variables

| Name          | Description                          | Example     |
|---------------|--------------------------------------|-------------|
| `PORT`        | Port the API runs on                 | `3000`      |
| `DB_HOST`     | Database address                     | `127.0.0.1` |
| `DB_PORT`     | Database port (set by `start-db.sh`) | `5432`      |
| `DB_NAME`     | Database name                        | `shop`      |
| `DB_USER`     | Database user                        | `postgres`  |
| `DB_PASSWORD` | Database password                    | `admin_pass`|
| `JWT_SECRET`  | Secret used to sign login tokens     | any long random string |

The database passwords in this project are for local development only. Change them before deploying anywhere public.
