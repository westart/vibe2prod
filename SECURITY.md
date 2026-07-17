# Security Policy

vibe2prod is built to be open for everyone and hard to break for anyone:
the default configuration is the hardened one, there is no "secure mode"
to remember to turn on.

## Supported versions

| Version | Supported |
| ------- | --------- |
| 0.1.x   | yes       |

## Reporting a vulnerability

Please do **not** open a public issue for security problems.

- Preferred: [GitHub private vulnerability reporting](https://github.com/westart/vibe2prod/security/advisories/new)
- Alternatively: email `security@systemconfig.it`

You can expect an acknowledgement within 72 hours. Once a fix is released,
the report and credit (if wanted) are published in the changelog.

## Scope notes

This project provisions and hardens real servers. Reports about the default
configuration shipping an insecure setting (open port, weak TLS, missing
hardening) are very much in scope — that configuration IS the product.

## Known trade-offs (read before you customize)

- **Docker bypasses ufw.** Docker writes its own iptables rules ahead of
  ufw's, so any port you publish in `docker-compose.yml` (`ports:`) is
  reachable from the internet even if ufw denies it. The default stack only
  publishes 80/443 and the Hetzner **cloud firewall** filters everything
  else regardless — that firewall is the authoritative layer, ufw is
  defense in depth. If you add a published port (e.g. `5432:5432` "just for
  debugging"), you must open it in the cloud firewall to reach it, and
  closing it there is what actually protects you.
- **Traefik mounts the Docker socket** (read-only) to discover containers.
  Socket access is root-equivalent on the host, so a Traefik compromise is
  a host compromise. This is the standard single-box trade-off; the socket
  is `:ro` and the dashboard/API are disabled. If your threat model demands
  more, put a socket proxy (e.g. tecnativa/docker-socket-proxy) between
  Traefik and the socket — and send a PR, it's on the wishlist.
- **Secrets live in `.env` on the server** (`/opt/vibe2prod/.env`, mode
  0600, root-owned until first deploy). The Postgres password also transits
  Hetzner user-data at first boot; cloud-init stores a root-only copy under
  `/var/lib/cloud/`. Anyone with your `HCLOUD_TOKEN` or root on the box has
  your database anyway — protect the token like a password.
