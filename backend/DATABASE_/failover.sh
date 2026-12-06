#!/bin/bash
# usage: ./failover.sh <node-to-stop> <node-to-promote>
# example: ./failover.sh pg-primary pg-replica
OLD=$1
NEW=$2
echo "1. Stopping $OLD (simulating crash)..."
docker stop $OLD
echo "2. Promoting $NEW..."
docker exec -u postgres $NEW psql -c "SELECT pg_promote();"
sleep 3
echo "3. Check (f = writable):"
docker exec -u postgres $NEW psql -d shop -c "SELECT pg_is_in_recovery();"
