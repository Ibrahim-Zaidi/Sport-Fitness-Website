#!/bin/bash
# Starts the primary + replica databases.
# The primary uses host port 5432; if that port is already in use, it falls back to 5434.
# DB_PORT in the backend's .env is updated to match.
# usage: ./start-db.sh   (run from anywhere)
set -e
cd "$(dirname "$0")"

ENV_FILE=../.env
FILES="-f docker-compose.yml"

port_in_use() {
  # Ignore a port held by our own pg-primary container (re-running this script).
  if docker port pg-primary 5432 2>/dev/null | grep -q ":$1\$"; then
    return 1
  fi
  netstat -an | grep -qE "[:.]$1 .*LISTEN"
}

if port_in_use 5432; then
  if port_in_use 5434; then
    echo "Ports 5432 and 5434 are both in use. Free one of them and retry." >&2
    exit 1
  fi
  PORT=5434
  FILES="$FILES -f docker-compose.alt-port.yml"
  echo "Port 5432 is busy, using 5434 for the primary."
else
  PORT=5432
fi

docker compose -p shop-db $FILES up -d

echo "Waiting for the primary to accept connections..."
until docker exec pg-primary pg_isready -h 127.0.0.1 -U postgres -d shop >/dev/null 2>&1; do sleep 1; done

if [ -f "$ENV_FILE" ]; then
  sed -i "s/^DB_PORT=.*/DB_PORT=$PORT/" "$ENV_FILE"
  echo "Set DB_PORT=$PORT in .env"
fi

echo "Database ready on localhost:$PORT (replica on localhost:5433)."
