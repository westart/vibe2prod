#!/usr/bin/env bash
#
# Pull the latest code and redeploy. Run on the server:
#
#   /opt/vibe2prod/common/scripts/update.sh
#
# Images are built BEFORE the containers are recreated, so the actual swap is
# a few seconds — no perceived downtime for the typical app.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
COMPOSE=(docker compose --env-file "$REPO_ROOT/.env" -f "$REPO_ROOT/common/docker-compose.yml")

info() { printf '\033[1;34m[INFO]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[WARN]\033[0m %s\n' "$*"; }
fail() { printf '\033[1;31m[FAIL]\033[0m %s\n' "$*" >&2; exit 1; }

cd "$REPO_ROOT"
[[ -f .env ]] || fail "No .env found in $REPO_ROOT"

info "Pulling latest code"
git pull --ff-only

info "Pulling base images and building the app"
"${COMPOSE[@]}" pull --ignore-buildable
"${COMPOSE[@]}" build

info "Recreating changed containers"
"${COMPOSE[@]}" up -d --remove-orphans

# An update that swaps in a broken build should fail HERE, not when the first
# user hits the site. Grep DOMAIN instead of sourcing .env — exported vars
# would override --env-file in any later compose call (see cloud-init.yml).
domain="$(grep '^DOMAIN=' "$REPO_ROOT/.env" | cut -d= -f2-)"
info "Waiting for https://$domain/health to answer..."
healthy=false
for _ in $(seq 1 24); do
  # -k: locally Traefik serves a self-signed certificate; this is a liveness
  # probe, not a trust decision.
  if curl -fsSk --max-time 5 "https://$domain/health" >/dev/null 2>&1; then
    healthy=true
    break
  fi
  sleep 5
done
if [[ "$healthy" != true ]]; then
  warn "App is NOT healthy after the update. Recent app logs:"
  "${COMPOSE[@]}" logs --tail 30 app
  fail "Roll back with: cd $REPO_ROOT && git reset --hard HEAD@{1} && common/scripts/update.sh"
fi

info "Cleaning up dangling images"
docker image prune -f >/dev/null

info "Update complete — app is healthy"
"${COMPOSE[@]}" ps
