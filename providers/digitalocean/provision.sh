#!/usr/bin/env bash
#
# Provision a DigitalOcean droplet for vibe2prod. Idempotent: safe to re-run,
# existing resources are detected and skipped.
#
# All logging goes to stderr. The ONLY stdout output is the droplet's public
# IPv4 address, which deploy.sh captures.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TEMPLATE="$REPO_ROOT/providers/digitalocean/cloud-init.yml"

info() { printf '\033[1;34m[INFO]\033[0m %s\n' "$*" >&2; }
warn() { printf '\033[1;33m[WARN]\033[0m %s\n' "$*" >&2; }
fail() { printf '\033[1;31m[FAIL]\033[0m %s\n' "$*" >&2; exit 1; }

if [[ -f "$REPO_ROOT/.env" ]]; then
  set -a
  # shellcheck disable=SC1091
  source "$REPO_ROOT/.env"
  set +a
fi

SERVER_NAME="${SERVER_NAME:-vibe2prod}"
DROPLET_SIZE="${DROPLET_SIZE:-s-1vcpu-2gb}"
DROPLET_REGION="${DROPLET_REGION:-fra1}"
DROPLET_IMAGE="${DROPLET_IMAGE:-ubuntu-26-04-x64}"
SSH_KEY_NAME="${SSH_KEY_NAME:-vibe2prod}"
FIREWALL_NAME="${FIREWALL_NAME:-$SERVER_NAME}"
REPO_URL="${REPO_URL:-https://github.com/westart/vibe2prod.git}"
GIT_REF="${GIT_REF:-main}"
SSH_PUBKEY=""
SSH_KEY_ID=""

find_ssh_pubkey() {
  if [[ -n "${SSH_KEY_PATH:-}" ]]; then
    [[ -f "$SSH_KEY_PATH" ]] || fail "SSH_KEY_PATH points to '$SSH_KEY_PATH' but the file does not exist"
    printf '%s' "$SSH_KEY_PATH"
    return
  fi
  local candidate
  for candidate in "$HOME/.ssh/id_ed25519.pub" "$HOME/.ssh/id_rsa.pub"; do
    if [[ -f "$candidate" ]]; then
      printf '%s' "$candidate"
      return
    fi
  done
  fail "No SSH public key found. Generate one with: ssh-keygen -t ed25519"
}

# doctl has no lookup-by-name: list and match the Name column ourselves.
ssh_key_id_by_name() {
  doctl compute ssh-key list --format ID,Name --no-header \
    | awk -v name="$SSH_KEY_NAME" '$2 == name { print $1; exit }'
}

firewall_id_by_name() {
  doctl compute firewall list --format ID,Name --no-header \
    | awk -v name="$FIREWALL_NAME" '$2 == name { print $1; exit }'
}

droplet_id_by_name() {
  doctl compute droplet list --format ID,Name --no-header \
    | awk -v name="$SERVER_NAME" '$2 == name { print $1; exit }'
}

ensure_ssh_key() {
  local pubkey_file
  pubkey_file="$(find_ssh_pubkey)"
  # Key type + key material only (NR==1 also drops trailing blank lines):
  # the comment is irrelevant and may contain characters that would break
  # the sed templating below.
  SSH_PUBKEY="$(awk 'NR==1 {print $1 " " $2}' "$pubkey_file")"
  SSH_KEY_ID="$(ssh_key_id_by_name)"
  if [[ -n "$SSH_KEY_ID" ]]; then
    local existing
    existing="$(doctl compute ssh-key get "$SSH_KEY_ID" --format PublicKey --no-header | awk 'NR==1 {print $1 " " $2}')"
    if [[ "$existing" != "$SSH_PUBKEY" ]]; then
      fail "A DigitalOcean ssh-key named '$SSH_KEY_NAME' exists but does not match $pubkey_file.
       Delete it (doctl compute ssh-key delete $SSH_KEY_ID) or set SSH_KEY_NAME in .env."
    fi
    info "SSH key '$SSH_KEY_NAME' already uploaded"
  else
    info "Uploading SSH key '$SSH_KEY_NAME' from $pubkey_file"
    SSH_KEY_ID="$(doctl compute ssh-key import "$SSH_KEY_NAME" \
      --public-key-file "$pubkey_file" --format ID --no-header)"
  fi
}

ensure_firewall() {
  if [[ -n "$(firewall_id_by_name)" ]]; then
    info "Firewall '$FIREWALL_NAME' already exists"
    return
  fi
  info "Creating firewall '$FIREWALL_NAME' (inbound: 22, 80, 443, icmp)"
  # Unlike Hetzner, a DO firewall also filters OUTBOUND traffic: without
  # explicit outbound rules the droplet cannot reach apt/Docker Hub and the
  # first boot never finishes.
  doctl compute firewall create \
    --name "$FIREWALL_NAME" \
    --inbound-rules "protocol:tcp,ports:22,address:0.0.0.0/0,address:::/0 protocol:tcp,ports:80,address:0.0.0.0/0,address:::/0 protocol:tcp,ports:443,address:0.0.0.0/0,address:::/0 protocol:icmp,address:0.0.0.0/0,address:::/0" \
    --outbound-rules "protocol:tcp,ports:all,address:0.0.0.0/0,address:::/0 protocol:udp,ports:all,address:0.0.0.0/0,address:::/0 protocol:icmp,address:0.0.0.0/0,address:::/0" \
    >&2
}

render_user_data() {
  local out
  out="$(mktemp)"
  sed \
    -e "s|__SSH_PUBKEY__|$SSH_PUBKEY|" \
    -e "s|__DOMAIN__|${DOMAIN:-auto}|" \
    -e "s|__ACME_EMAIL__|${ACME_EMAIL:-}|" \
    -e "s|__POSTGRES_USER__|${POSTGRES_USER:-app}|" \
    -e "s|__POSTGRES_DB__|${POSTGRES_DB:-app}|" \
    -e "s|__POSTGRES_PASSWORD__|$POSTGRES_PASSWORD|" \
    -e "s|__REPO_URL__|$REPO_URL|" \
    -e "s|__GIT_REF__|$GIT_REF|" \
    "$TEMPLATE" > "$out"
  printf '%s' "$out"
}

attach_firewall() {
  local droplet_id="$1" firewall_id
  firewall_id="$(firewall_id_by_name)"
  [[ -n "$firewall_id" ]] || fail "Firewall '$FIREWALL_NAME' disappeared mid-provision"
  if doctl compute firewall get "$firewall_id" --format DropletIDs --no-header | grep -qw "$droplet_id"; then
    info "Firewall '$FIREWALL_NAME' already attached to the droplet"
  else
    info "Attaching firewall '$FIREWALL_NAME' to the droplet"
    doctl compute firewall add-droplets "$firewall_id" --droplet-ids "$droplet_id" >&2
  fi
}

ensure_droplet() {
  local droplet_id
  droplet_id="$(droplet_id_by_name)"
  if [[ -n "$droplet_id" ]]; then
    warn "Droplet '$SERVER_NAME' already exists — skipping creation."
    warn "Note: cloud-init only runs on first boot. To start over: doctl compute droplet delete $SERVER_NAME"
  else
    local user_data
    user_data="$(render_user_data)"
    info "Creating $DROPLET_SIZE droplet '$SERVER_NAME' in $DROPLET_REGION ($DROPLET_IMAGE)"
    doctl compute droplet create "$SERVER_NAME" \
      --size "$DROPLET_SIZE" \
      --image "$DROPLET_IMAGE" \
      --region "$DROPLET_REGION" \
      --ssh-keys "$SSH_KEY_ID" \
      --user-data-file "$user_data" \
      --wait >&2
    rm -f "$user_data"
    droplet_id="$(droplet_id_by_name)"
    [[ -n "$droplet_id" ]] || fail "Droplet was created but cannot be found by name '$SERVER_NAME'"
  fi
  # A droplet without a firewall is open on every port until ufw comes up
  # inside — attach as early as possible.
  attach_firewall "$droplet_id"
  doctl compute droplet get "$droplet_id" --format PublicIPv4 --no-header
}

main() {
  command -v doctl >/dev/null 2>&1 \
    || fail "doctl CLI not found. Install it: https://docs.digitalocean.com/reference/doctl/how-to/install/"
  doctl account get >/dev/null 2>&1 \
    || fail "doctl is not authenticated. Run 'doctl auth init' or export DIGITALOCEAN_ACCESS_TOKEN."
  [[ -n "${POSTGRES_PASSWORD:-}" ]] \
    || fail "POSTGRES_PASSWORD is empty. Run ./deploy.sh digitalocean (it generates one), or set it in .env."

  # DO retires droplet sizes now and then, same as Hetzner renames plans.
  # Fail early with the current catalog instead of mid-provision.
  if ! doctl compute size list --format Slug --no-header | grep -qx "$DROPLET_SIZE"; then
    warn "Droplet size '$DROPLET_SIZE' does not exist. Currently available:"
    doctl compute size list >&2
    fail "Set DROPLET_SIZE in .env to one of the sizes above."
  fi

  ensure_ssh_key
  ensure_firewall
  ensure_droplet
}

main "$@"
