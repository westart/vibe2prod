# Security Policy

The default configuration is the hardened one. There is no "secure mode" to
enable and nothing to remember after deploy.

## What is enforced

Host (cloud-init, first boot):

- SSH: key-only, `PermitRootLogin no`, `PasswordAuthentication no`,
  `MaxAuthTries 3`, `X11Forwarding no`. Drop-in named `00-vibe2prod.conf`
  deliberately — sshd takes the first value per option in lexical include
  order.
- Firewall, two layers: provider cloud firewall and ufw, both default-deny
  inbound, both allowing only 22/80/443 (+ICMP at the cloud layer).
- fail2ban on sshd: 5 failures / 10 min → 1 h ban (systemd backend; Ubuntu
  24.04+ has no auth.log).
- unattended-upgrades active from first boot.

Stack:

- TLS ≥ 1.2 only, modern cipher suites, Let's Encrypt with auto-renewal.
- HTTP 301→HTTPS. HSTS (1 year, no subdomains — see trade-offs),
  `X-Frame-Options: DENY`, `nosniff`, restrictive Permissions-Policy.
- Traefik dashboard and API disabled. Version check and telemetry disabled.
- All containers run with `no-new-privileges`; app and db processes run as
  non-root users inside their containers.
- Postgres is not published on any host port; it is reachable only on the
  compose network.

## Reporting a vulnerability

Do **not** open a public issue.

- Preferred: [GitHub private vulnerability reporting](https://github.com/westart/vibe2prod/security/advisories/new)
- Alternative: `security@systemconfig.it`

Acknowledgement within 72 hours. Fix, report and credit (if wanted) are
published in the changelog.

## Supported versions

| Version | Supported |
| ------- | --------- |
| 0.1.x   | yes       |

## Scope

This project provisions and hardens real servers. A default that ships an
insecure setting — open port, weak TLS, missing hardening — is a valid
report. That configuration is the product.

## Known trade-offs

Read this before customizing.

- **Docker bypasses ufw.** Docker inserts its iptables rules ahead of ufw's.
  Any port published in `docker-compose.yml` (`ports:`) is reachable from
  the internet regardless of ufw. The cloud firewall is the authoritative
  layer; ufw is defense in depth. If you publish a port (e.g. `5432:5432`
  "for debugging"), the cloud firewall is what actually blocks it — and
  opening it there exposes it, full stop.
- **Traefik mounts the Docker socket** (`:ro`) for container discovery.
  Socket access is root-equivalent on the host: a Traefik compromise is a
  host compromise. Standard single-box trade-off; dashboard and API are off.
  If your threat model requires more, put a socket proxy
  (e.g. `tecnativa/docker-socket-proxy`) between Traefik and the socket —
  PRs welcome.
- **HSTS does not include subdomains.** With the sslip.io fallback you do
  not own the parent domain; on your own domain you may have non-TLS
  subdomains. Opt in (`stsIncludeSubdomains`) once you know you want it.
- **Secrets live in `.env`** on the operator machine and on the server
  (`/opt/vibe2prod/.env`, mode 0600). The Postgres password transits
  provider user-data at first boot; cloud-init keeps a root-only copy under
  `/var/lib/cloud/`. Anyone with your provider API token or root on the box
  has your database. Protect the token like a password.
- **The database password is generated with 32 alphanumeric characters**
  (~190 bits) from `/dev/urandom` and never leaves the machines involved.
  If you set your own, you get what you set.
