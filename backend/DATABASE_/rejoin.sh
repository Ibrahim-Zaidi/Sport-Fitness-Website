#!/bin/bash
# usage: ./rejoin.sh <current-primary> <node-to-rebuild>
# example: ./rejoin.sh pg-primary pg-replica
set -e
PRIMARY=$1
STANDBY=$2
VOL=shop-db_${STANDBY#pg-}_data

echo "1. Creating replication slot on $PRIMARY (if missing)..."
docker exec -u postgres $PRIMARY psql -c "SELECT pg_create_physical_replication_slot('replica_slot') WHERE NOT EXISTS (SELECT 1 FROM pg_replication_slots WHERE slot_name='replica_slot');"

echo "2. Removing old $STANDBY and its data..."
docker compose rm -sf $STANDBY
docker volume rm $VOL

echo "3. Copying fresh data from $PRIMARY..."
docker run --rm -u postgres -e PGPASSWORD=repl_pass \
  -v $VOL:/var/lib/postgresql/data --network shop-db_backend \
  postgres:16 pg_basebackup -h $PRIMARY -U replicator -D /var/lib/postgresql/data -R -X stream -S replica_slot -P

echo "4. Fixing folder permissions..."
docker run --rm -u root -v $VOL:/var/lib/postgresql/data postgres:16 chmod 700 /var/lib/postgresql/data

echo "5. Starting $STANDBY as standby..."
docker compose up -d $STANDBY
sleep 5
docker exec -u postgres $PRIMARY psql -c "SELECT client_addr, state FROM pg_stat_replication;"
