# vibe2prod

[![ci](https://github.com/westart/vibe2prod/actions/workflows/ci.yml/badge.svg)](https://github.com/westart/vibe2prod/actions/workflows/ci.yml)
[![license: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![release](https://img.shields.io/github/v/release/westart/vibe2prod)](https://github.com/westart/vibe2prod/releases)

One command from an empty cloud account to your app live on HTTPS:
Traefik v3 → your container → Postgres 18, on a hardened Ubuntu 26.04 VPS.
Implementation: bash + cloud-init + docker compose. No Terraform, no
Kubernetes, no agents on the box.

This is the open-source foundation of [systemconfig.it](https://systemconfig.it)
products, designed and maintained by [Marco Serritella](https://serritella.cloud).
The configuration in this repo is the one running in production.

## Requirements

- Operator machine: `bash`, `curl`, `ssh`, an SSH keypair
  (`~/.ssh/id_ed25519.pub` or `~/.ssh/id_rsa.pub`; override with `SSH_KEY_PATH`).
- Hetzner: [hcloud CLI](https://github.com/hetznercloud/cli#installation) +
  `HCLOUD_TOKEN` (or an hcloud context).
- DigitalOcean: [doctl](https://docs.digitalocean.com/reference/doctl/how-to/install/),
  authenticated (`doctl auth init` or `DIGITALOCEAN_ACCESS_TOKEN`).
- Local mode: Docker with the compose plugin.

## Deploy

```sh
git clone https://github.com/westart/vibe2prod.git && cd vibe2prod
export HCLOUD_TOKEN=your-token
./deploy.sh hetzner
```

DigitalOcean: `doctl auth init`, then `./deploy.sh digitalocean`.
Local: `./deploy.sh local` → `https://localhost` (self-signed certificate;
the browser warning is expected).

`.env` is created from `.env.example` on first run; every default works
unmodified. `POSTGRES_PASSWORD` is generated (32 alphanumeric chars) and
written back to `.env` if left empty.

The script exits successfully only after `GET /health` over HTTPS returns a
successful Postgres round trip. Poll interval 5 s, timeout 600 s (override
with the `DEPLOY_TIMEOUT` environment variable, in seconds). On timeout it
prints the tail of the server's cloud-init log over SSH and exits non-zero.

Domains:

- `DOMAIN=auto` (default): the app is served at `https://<ip-with-dashes>.sslip.io`
  with a real Let's Encrypt certificate. No DNS setup.
- Custom domain: set `DOMAIN`, point an A record at the server IP. The record
  can be created after deploy; Let's Encrypt retries until DNS resolves.

## What it provisions

Provisioning (operator machine, idempotent — re-runs detect existing
resources and skip them):

1. SSH public key uploaded to the provider. Aborts if a key with the same
   name exists but does not match your local key.
2. Cloud firewall: inbound 22, 80, 443, ICMP; nothing else. On DigitalOcean
   the firewall also carries explicit outbound allow rules — DO firewalls
   filter outbound traffic, and without them first boot hangs on apt.
3. Server (Hetzner default: CX23, `nbg1`) or droplet (DO default:
   `s-1vcpu-2gb`, `fra1`), created with cloud-init user-data. Instance
   type/size is validated against the provider's live catalog before
   anything is created.

First boot (cloud-init, runs exactly once):

- `deploy` user: sudo, key-only. `PermitRootLogin no`,
  `PasswordAuthentication no`, `MaxAuthTries 3`.
- ufw: default deny inbound, allow 22/80/443.
- fail2ban on sshd (systemd backend), unattended-upgrades enabled.
- 1 GB swap file (small VPSes OOM during the first image build without it).
- Docker Engine + compose plugin from the official Docker apt repo.
- Clones `REPO_URL` at `GIT_REF` to `/opt/vibe2prod`, writes `.env`, runs
  `docker compose up -d --build`. All network steps retry 3× with backoff.

Log of everything above: `/var/log/cloud-init-output.log` on the server.

## The stack

| Service | Image | Notes |
| ------- | ----- | ----- |
| traefik | `traefik:v3.6` | Let's Encrypt HTTP-01, 80→443 redirect, HSTS + security headers, TLS ≥ 1.2, dashboard off, telemetry off |
| app     | built from `common/app/` | listens on 3000, receives `DATABASE_URL` |
| db      | `postgres:18-alpine` | named volume, healthcheck; not exposed to the network |

All containers: `restart: unless-stopped`, `no-new-privileges`, json-file
logs capped at 10 MB × 3.

## Bring your own app

The bundled Node app is a placeholder. The contract for replacing it:

1. Fork this repo.
2. Replace the contents of `common/app/`. Your app must:
   - build from a `Dockerfile`;
   - listen on port 3000 (or change
     `traefik.http.services.app.loadbalancer.server.port` in
     `common/docker-compose.yml`);
   - connect to Postgres via the injected `DATABASE_URL`;
   - implement `GET /health` returning 200 only when its dependencies work.
     Deploy and update both gate on this endpoint — a static 200 defeats it.
3. Point `REPO_URL` in `.env` at your fork. Deploy.

## Operations

On the server (`ssh deploy@<ip>`), the repo lives at `/opt/vibe2prod`:

| Task | Command |
| ---- | ------- |
| Deploy new code | `common/scripts/update.sh` — pull, build, swap. Builds before the swap (seconds of downtime), then polls `/health` for up to 2 min; on failure prints the app logs and the exact rollback command. |
| Backup | `common/scripts/backup-db.sh` — gzipped `pg_dump`, 7-day rotation. Cron line in the file header. |
| Restore | `common/scripts/restore-db.sh <file.sql.gz>` — **drops and recreates the database**, typed confirmation required. |
| Logs | `docker compose --env-file .env -f common/docker-compose.yml logs -f` |

From the operator machine:

| Task | Command |
| ---- | ------- |
| Re-deploy / recover | `./deploy.sh hetzner` (or `digitalocean`) — safe to re-run |
| Teardown | `./deploy.sh destroy [hetzner\|digitalocean]` — deletes server (disk and database included), firewall, SSH key. Requires typing the server name. |

## Configuration reference (`.env`)

Values must not contain spaces, quotes, or `|` (used as the sed delimiter in
templating). Keep `POSTGRES_PASSWORD` alphanumeric — it is embedded in a URL.

| Variable | Default | Purpose |
| -------- | ------- | ------- |
| `DOMAIN` | `auto` | `auto` = sslip.io fallback; otherwise your FQDN |
| `ACME_EMAIL` | empty | Let's Encrypt contact; empty → `admin@$DOMAIN` |
| `POSTGRES_USER` | `app` | database role |
| `POSTGRES_DB` | `app` | database name |
| `POSTGRES_PASSWORD` | empty | empty → generated on first deploy, written back |
| `SERVER_NAME` | `vibe2prod` | server/droplet and firewall name, all providers |
| `SERVER_TYPE` | `cx23` | Hetzner plan |
| `SERVER_LOCATION` | `nbg1` | Hetzner location |
| `SERVER_IMAGE` | `ubuntu-26.04` | Hetzner image |
| `DROPLET_SIZE` | `s-1vcpu-2gb` | DO size slug |
| `DROPLET_REGION` | `fra1` | DO region |
| `DROPLET_IMAGE` | `ubuntu-26-04-x64` | DO image slug |
| `SSH_KEY_PATH` | empty | empty → `~/.ssh/id_ed25519.pub`, then `~/.ssh/id_rsa.pub` |
| `SSH_KEY_NAME` | `vibe2prod` | key object name at the provider |
| `REPO_URL` | this repo | what the server clones on first boot |
| `GIT_REF` | `main` | branch/tag to clone |

## Costs

- Hetzner CX23 (2 vCPU, 4 GB): ≈ €4/month incl. IPv4.
  [Pricing](https://www.hetzner.com/cloud#pricing).
- DigitalOcean s-1vcpu-2gb (1 vCPU, 2 GB): ≈ $12/month.
  [Pricing](https://www.digitalocean.com/pricing/droplets).

Backups, snapshots and traffic overages are extra on both. The default
deploy uses none of them.

## Limits

Deliberate. If you need these, this is the wrong tool:

- Single VPS. No high availability, no failover.
- One app per box.
- No monitoring/alerting (roadmap, opt-in when it lands).
- No CI/CD — `update.sh` is the whole pipeline.

## Troubleshooting

- Deploy timed out: the log tail is printed automatically. Full log:
  `ssh deploy@<ip>` → `sudo tail -n 100 /var/log/cloud-init-output.log`.
- cloud-init runs once, on first boot. Changing it does nothing to an
  existing server: `./deploy.sh destroy`, then deploy again.
- Re-running any deploy or provision command is safe; existing resources
  are skipped.

## Security

Hardened by default; there is no "secure mode" to enable. Threat model,
known trade-offs (Docker vs ufw, the Traefik socket mount, secret storage)
and vulnerability reporting: [SECURITY.md](SECURITY.md). Read it before you
customize anything.

## Roadmap

Tracked as [issues](https://github.com/westart/vibe2prod/issues):

- ~~v0.2.0 — DigitalOcean provider~~ — shipped
- Off-site backups to S3-compatible storage (Hetzner Object Storage, DO Spaces)
- Optional monitoring (uptime + basic host metrics, opt-in)
- Non-Node demo app variants (static site, Python, Go)

New providers follow `providers/hetzner/`: `provision.sh` prints only the
server IP on stdout, logs to stderr, and is idempotent. PRs welcome.

## AI-assisted, human-supervised

Built with AI assistance ([Claude Code](https://claude.com/claude-code);
[CLAUDE.md](CLAUDE.md) is the project briefing). Every line is reviewed,
tested and signed off by a human who runs servers for a living. The gotchas
documented in the code (Traefik vs Docker 29, the PG18 data mount, compose
env precedence) came from real debugging, not from a prompt.

## License

[MIT](LICENSE) © Westart — [Marco Serritella](https://serritella.cloud)

Need this deployed, hardened and maintained for you? → [systemconfig.it](https://systemconfig.it)
