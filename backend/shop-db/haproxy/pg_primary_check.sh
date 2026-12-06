#!/bin/sh
# Exit 0 only if the server is a writable primary
H="${HAPROXY_SERVER_ADDR:-$3}"
P="${HAPROXY_SERVER_PORT:-$4}"
R=$(PGPASSWORD=admin_pass PGCONNECT_TIMEOUT=2 /usr/bin/psql -h "$H" -p "$P" -U postgres -d shop -Atc "SELECT pg_is_in_recovery()" 2>/dev/null)
[ "$R" = "f" ]
