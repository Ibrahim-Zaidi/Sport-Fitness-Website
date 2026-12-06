#!/bin/bash
if [ -z "$(ls -A $PGDATA 2>/dev/null)" ]; then
  until PGPASSWORD=repl_pass pg_basebackup -h pg-primary -U replicator \
        -D "$PGDATA" -R -X stream -S replica_slot -P; do
    echo "waiting for primary..."; sleep 2
  done
  chmod 700 "$PGDATA"
fi
exec postgres -c hot_standby=on
