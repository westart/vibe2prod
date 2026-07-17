#!/usr/bin/env bash
#
# Restore a backup produced by backup-db.sh. Run on the server, as a user in
# the docker group (e.g. deploy):
#
#   /opt/vibe2prod/common/scripts/restore-db.sh backups/app-20260101-030000.sql.gz
#
# The target database is DROPPED and recreated before the restore — that is
# the whole point, but it means everything written after the backup is lost.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
COMPOSE=(docker compose --env-file "$REPO_ROOT/.env" -f "$REPO_ROOT/common/docker-compose.yml")

info() { printf '\033[1;34m[INFO]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[WARN]\033[0m %s\n' "$*"; }
fail() { printf '\033[1;31m[FAIL]\033[0m %s\n' "$*" >&2; exit 1; }

[[ $# -eq 1 ]] || fail "Usage: $(basename "$0") <backup-file.sql.gz>"
backup_file="$1"
[[ -f "$backup_file" ]] || fail "Backup file not found: $backup_file"
[[ -f "$REPO_ROOT/.env" ]] || fail "No .env found in $REPO_ROOT"

set -a
# shellcheck disable=SC1091
source "$REPO_ROOT/.env"
set +a

gunzip -t "$backup_file" || fail "Backup file is not a valid gzip archive: $backup_file"

warn "About to DROP database '$POSTGRES_DB' and restore it from:"
warn "  $backup_file"
warn "Everything written to the database after that backup is lost."
read -r -p "Type the database name to confirm: " answer
[[ "$answer" == "$POSTGRES_DB" ]] || fail "Confirmation did not match '$POSTGRES_DB' — nothing touched."

# FORCE (PG13+) kicks out live connections (the app pool would otherwise
# block the drop). The app reconnects on its next query.
info "Dropping and recreating database '$POSTGRES_DB'"
"${COMPOSE[@]}" exec -T db psql -U "$POSTGRES_USER" -d postgres -v ON_ERROR_STOP=1 \
  -c "DROP DATABASE IF EXISTS \"$POSTGRES_DB\" WITH (FORCE);" \
  -c "CREATE DATABASE \"$POSTGRES_DB\" OWNER \"$POSTGRES_USER\";"

info "Restoring from $backup_file"
gunzip -c "$backup_file" | "${COMPOSE[@]}" exec -T db psql -U "$POSTGRES_USER" \
  -d "$POSTGRES_DB" -v ON_ERROR_STOP=1 -q

info "Restore complete. Verify: curl -fsS https://\$DOMAIN/health"
