#!/bin/bash
# Role-aware entrypoint shared by pg-primary and pg-replica.
#
# A node never decides on its own to become primary while its peer already is one.
# On every start it looks at the peer and its own data directory:
#
#   data dir empty        + peer is primary   -> clone the peer (pg_basebackup), start as standby
#   data dir empty        + INITIAL_ROLE=primary, no primary found -> normal initdb, start as primary
#   data dir empty        + INITIAL_ROLE=standby -> wait until the peer is primary, then clone it
#   node was a standby                          -> start as standby (it follows the peer's timeline)
#   node was a primary    + peer is now primary -> this node is stale (it was failed over):
#                                                  re-clone from the new primary, start as standby
#   node was a primary    + peer not primary    -> start as primary
#
# Safety guard: a node only discards its data if the peer's timeline is >= its own.
# If this node's timeline is newer, the peer is the stale one, so it refuses to start
# instead of overwriting newer data, and asks for an operator.
set -euo pipefail

: "${PEER_HOST:?PEER_HOST must be set}"
ROLE="${INITIAL_ROLE:-standby}"
PGDATA="${PGDATA:-/var/lib/postgresql/data}"
REPL_USER="${REPL_USER:-replicator}"
REPL_PASSWORD="${REPL_PASSWORD:-repl_pass}"
SU="${POSTGRES_USER:-postgres}"
SU_PASSWORD="${POSTGRES_PASSWORD:-}"
export PGDATA

log() { echo "[node-entrypoint $(hostname)] $*"; }

peer_sql() {
    PGPASSWORD="$SU_PASSWORD" PGCONNECT_TIMEOUT=3 \
        psql -h "$PEER_HOST" -U "$SU" -d postgres -Atc "$1" 2>/dev/null || true
}
peer_is_primary() { [ "$(peer_sql 'SELECT pg_is_in_recovery()')" = "f" ]; }

# Timeline of the peer's current WAL position (first 8 hex digits of the WAL file name)
peer_timeline() {
    local hex; hex=$(peer_sql "SELECT substr(pg_walfile_name(pg_current_wal_lsn()), 1, 8)")
    [ -n "$hex" ] && echo $((16#$hex)) || echo 0
}
# Timeline recorded in this node's own (stopped) data directory
my_timeline() {
    gosu postgres pg_controldata "$PGDATA" | awk -F: '/Latest checkpoint.s TimeLineID/ {gsub(/ /, "", $2); print $2}'
}

clone_from_peer() {
    log "cloning data from $PEER_HOST (pg_basebackup) ..."
    find "$PGDATA" -mindepth 1 -delete
    until PGPASSWORD="$REPL_PASSWORD" gosu postgres \
            pg_basebackup -h "$PEER_HOST" -U "$REPL_USER" -D "$PGDATA" -R -X stream -c fast; do
        log "pg_basebackup failed, retrying in 2s ..."
        find "$PGDATA" -mindepth 1 -delete
        sleep 2
    done
    chmod 700 "$PGDATA"
    log "clone complete: starting as standby of $PEER_HOST"
}

mkdir -p "$PGDATA"
chown postgres:postgres "$PGDATA"
chmod 700 "$PGDATA"

if [ ! -s "$PGDATA/PG_VERSION" ]; then
    if peer_is_primary; then
        clone_from_peer
    elif [ "$ROLE" = "primary" ]; then
        log "empty data directory and no primary found: initialising as primary"
    else
        until peer_is_primary; do log "waiting for $PEER_HOST to become primary ..."; sleep 2; done
        clone_from_peer
    fi
elif [ -f "$PGDATA/standby.signal" ]; then
    log "existing standby: starting and following $PEER_HOST"
elif peer_is_primary; then
    mine=$(my_timeline); theirs=$(peer_timeline)
    if [ "${mine:-0}" -gt "$theirs" ]; then
        log "REFUSING TO START: this node (timeline $mine) is newer than primary $PEER_HOST (timeline $theirs)."
        log "Both nodes are primaries. Stop $PEER_HOST, start this node, then restart $PEER_HOST so it rejoins as standby."
        exit 1
    fi
    log "this node was failed over (timeline $mine); $PEER_HOST is primary on timeline $theirs: rejoining as standby"
    clone_from_peer
else
    log "existing primary data and no other primary: starting as primary"
fi

# Auto-promote watcher: if this node is running as standby and PEER_HOST becomes
# unreachable for 3 consecutive checks (~6s), automatically promote to primary.
(
    set +e
    until gosu postgres pg_isready -U "$SU" -q 2>/dev/null; do sleep 2; done
    misses=0
    while true; do
        sleep 2
        in_rec=$(PGPASSWORD="$SU_PASSWORD" gosu postgres psql -U "$SU" -d postgres -Atc "SELECT pg_is_in_recovery();" 2>/dev/null || true)
        if [ "$in_rec" = "f" ]; then
            exit 0
        fi
        if [ "$in_rec" = "t" ]; then
            if PGPASSWORD="$SU_PASSWORD" PGCONNECT_TIMEOUT=2 pg_isready -h "$PEER_HOST" -p 5432 -U "$SU" -q 2>/dev/null; then
                misses=0
            else
                misses=$((misses + 1))
                log "auto-failover: $PEER_HOST unreachable ($misses/3)"
                if [ "$misses" -ge 3 ]; then
                    log "auto-failover: promoting $(hostname) to primary..."
                    PGPASSWORD="$SU_PASSWORD" gosu postgres psql -U "$SU" -d postgres -c "SELECT pg_promote();" >/dev/null 2>&1
                    exit 0
                fi
            fi
        fi
    done
) &

exec docker-entrypoint.sh "$@"
