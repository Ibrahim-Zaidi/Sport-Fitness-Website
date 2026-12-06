#!/bin/bash
psql -U postgres -c "CREATE ROLE replicator WITH REPLICATION LOGIN PASSWORD 'repl_pass';"
echo "host replication replicator all scram-sha-256" >> "$PGDATA/pg_hba.conf"
psql -U postgres -c "SELECT pg_create_physical_replication_slot('replica_slot');"
