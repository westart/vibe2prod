# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- DigitalOcean provider: `./deploy.sh digitalocean` (and
  `./deploy.sh destroy digitalocean`). Idempotent `providers/digitalocean/`
  following the Hetzner pattern: SSH key upload, cloud firewall (with the
  outbound allow rules DO firewalls require), droplet + first-boot hardening
  via cloud-init, size validated against the live catalog. Defaults:
  `s-1vcpu-2gb` in `fra1` on Ubuntu 26.04.

- `./deploy.sh destroy`: tears down the Hetzner server, firewall and SSH key
  after a typed confirmation (the disk — database included — is gone for good).
- `common/scripts/restore-db.sh`: restore a `backup-db.sh` dump (drop +
  recreate + import, with typed confirmation and gzip integrity check).
- CI smoke test: boots the full stack (Traefik → app → Postgres 18) on every
  push/PR and requires `/health` to answer with a real Postgres round trip.
- CI now shellchecks the bootstrap script embedded in `cloud-init.yml` and
  validates the file against the cloud-config schema (not just YAML syntax).
- Dependabot: weekly bumps for Docker images (Traefik, Postgres, Node),
  GitHub Actions and the demo app's npm dependencies.
- SECURITY.md documents the known trade-offs: Docker publishing bypasses ufw
  (the cloud firewall is the authoritative layer), the Traefik Docker-socket
  mount, and where secrets live.

### Changed

- README rewritten: technical and direct — exact provisioning steps, stack
  table, the bring-your-own-app contract, an operations table and a full
  `.env` reference. SECURITY.md now lists what is actually enforced (sshd,
  firewall layers, fail2ban thresholds, TLS, container policy) next to the
  known trade-offs.
- `update.sh` verifies `/health` after the container swap and prints the app
  logs plus a rollback command if the new build is broken.
- `deploy.sh hetzner` fetches the cloud-init log tail over SSH when the
  deploy times out, instead of only telling you how to do it.
- First-boot bootstrap retries network steps (Docker GPG key, apt, git clone,
  metadata) — a single hiccup no longer forces a server recreate.

### Security

- All containers now run with `no-new-privileges`, blocking privilege
  escalation via setuid binaries inside the containers.

## [0.1.0] - 2026-06-11

First public release: fresh Hetzner Cloud account → demo app live on HTTPS in
under 5 minutes, one command.

### Added

- `deploy.sh` single entrypoint: `hetzner` (provision + deploy) and `local`
  (run the stack with docker compose) modes.
- Hetzner provider: idempotent `provision.sh` (server, cloud firewall, SSH key
  upload via the hcloud CLI) and `cloud-init.yml` first-boot hardening:
  non-root `deploy` user, key-only SSH, root login disabled, ufw
  (deny-in / 22, 80, 443), fail2ban sshd jail, unattended-upgrades, Docker
  Engine + compose plugin from the official repo, 1 GB swap file.
- Stack: Traefik v3 (Let's Encrypt HTTP-01, 80→443 redirect, security
  headers, TLS ≥ 1.2, dashboard off), demo Node.js app (multi-stage build,
  non-root image, `/health` with a real Postgres query), Postgres 18 with
  named volume and healthcheck. Log rotation on all containers.
- `DOMAIN=auto` fallback: HTTPS via sslip.io with a real certificate when no
  domain is configured.
- Operational scripts: `backup-db.sh` (pg_dump + 7-day rotation, cron-ready)
  and `update.sh` (pull, build, fast container swap).
- CI: shellcheck, hadolint, `docker compose config`, cloud-init YAML check.
- Docs: README, security policy, MIT license.

[Unreleased]: https://github.com/westart/vibe2prod/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/westart/vibe2prod/releases/tag/v0.1.0
