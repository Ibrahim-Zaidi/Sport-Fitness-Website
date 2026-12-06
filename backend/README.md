# Sport & Fitness Backend

API for a sport and fitness marketplace. Built with Node.js, Express and PostgreSQL.

## Setup

You need Node.js and Docker. Run these from the `backend` folder.

```bash
npm install
cp .env.example .env        # then set JWT_SECRET in .env
./DATABASE_/start-db.sh     # starts the database with sample data
npm run dev                 # starts the API on http://localhost:3000
```

## Endpoints

| Method | URL                   | Description              |
|--------|-----------------------|--------------------------|
| GET    | `/api/products`       | List products            |
| GET    | `/api/products/:id`   | Get one product          |
| GET    | `/api/categories`     | List categories          |
| POST   | `/api/users/register` | Create an account        |
| POST   | `/api/users/login`    | Log in, returns a token  |
| GET    | `/api/users/me`       | Current user (needs token) |

Send the token as `Authorization: Bearer <token>`.

## Database

`start-db.sh` runs PostgreSQL in Docker on port 5432 (or 5434 if 5432 is busy) with a backup copy on port 5433.

To reset it to the sample data:

```bash
docker compose -p shop-db -f DATABASE_/docker-compose.yml down -v
./DATABASE_/start-db.sh
```
