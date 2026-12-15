# homeserver

Docker Compose setup for an Intel N100 NUC running Ubuntu Server LTS.

| Stack     | Services                                              |
|-----------|-------------------------------------------------------|
| `network` | AdGuard Home (LAN DNS + ad-blocking)                  |
| `media`   | Jellyfin (QuickSync), qBittorrent, Prowlarr, Sonarr, Radarr, Seerr, Maintainerr, Bazarr, FlareSolverr, Decluttarr |
| `auth`    | Authentik (SSO) + its Postgres + LDAP outpost         |
| `dashboard` | Glance                                              |
| `proxy`   | Caddy: `https://<app>.balssh.com` with a wildcard Let's Encrypt cert |

Remote access is via Tailscale on the host: nothing is port-forwarded.

HTTPS: Caddy (built with the Cloudflare DNS module) gets a `*.balssh.com` certificate via the DNS-01
challenge, so the server never needs to be reachable from the internet. The names only resolve through
AdGuard's rewrite (`*.balssh.com → 192.168.0.76`), i.e. on the LAN or over Tailscale; there are no public records.

## Logins (Authentik)

One account in Authentik (`https://auth.balssh.com`) is used everywhere:

- **Admin apps** (dashboard, Sonarr, Radarr, Prowlarr, Bazarr, qBittorrent, AdGuard, Maintainerr): Caddy asks Authentik
  first (`import sso` in the Caddyfile, domain-wide forward auth, one session for all). Their own logins are
  off ("External" auth / no users / subnet bypass) and their ports are not published, so Caddy is the only way in.
- **Jellyfin**: LDAP-Auth plugin -> Authentik LDAP outpost. Works in every client (TV, phone), same password.
  Users must be in the Authentik group **Jellyfin Users**; members of **authentik Admins** become Jellyfin admins.
- **Seerr**: logs in through Jellyfin, so the same account.

Add a person: Authentik admin -> Directory -> Users -> create, add to *Jellyfin Users*.
Admin apps are open to any Authentik user; restrict with a policy on the *Home server* application if you add others.

Published ports: 80/443 (Caddy), 53 (DNS), 8096 (Jellyfin, for TV apps), 6881 (torrents).

## Layout

```
compose.yaml          # includes every stack: one `docker compose up -d`
stacks/<stack>/       # compose file (+ config) per stack
host/setup.sh         # idempotent host bootstrap
.env.example          # copy to .env on the server
```

On the server: config/state lives in `/srv/appdata/<app>`, media and downloads in `/srv/data`
(`torrents/` and `media/` on one filesystem so the *arrs hardlink instead of copying).

## Bootstrap a fresh machine

```sh
git clone https://github.com/Balssh/homeserver.git ~/homeserver && cd ~/homeserver
sudo ./host/setup.sh                  # docker, tailscale, DNS, ssh hardening, /srv dirs
sudo tailscale up --ssh --advertise-routes=192.168.0.0/24 --accept-dns=false
cp .env.example .env && chmod 600 .env && $EDITOR .env  # RENDER_GID from setup.sh, CF_API_TOKEN
docker compose up -d
```

Then:

1. **AdGuard**: its UI isn't published, so run the first-run wizard through an SSH tunnel:
   `ssh -L 3000:$(ssh nuc docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' adguard):3000 nuc`,
   open `http://localhost:3000`, keep the admin port **3000**, then set `users: []` in `AdGuardHome.yaml` (Authentik guards it).
   Add a DNS rewrite `*.balssh.com → 192.168.0.76`.
2. **Router**: DHCP primary DNS → `192.168.0.76`, plus an address reservation for the server.
3. **Tailscale admin**: approve the subnet route, and set the tailnet DNS nameserver to the server's
   Tailscale IP, restricted to `balssh.com` (split DNS), so the names work away from home.
4. **Cloudflare token**: My Profile → API Tokens → *Edit zone DNS* template, scoped to `balssh.com`.

## URLs

| App         | URL                          | Login            |
|-------------|------------------------------|------------------|
| Dashboard   | https://home.balssh.com      | Authentik        |
| Authentik   | https://auth.balssh.com      | Authentik        |
| Jellyfin    | https://jellyfin.balssh.com  | Authentik (LDAP) |
| Seerr       | https://requests.balssh.com  | via Jellyfin     |
| Maintainerr | https://cleanup.balssh.com   | Authentik        |
| Sonarr      | https://sonarr.balssh.com    | Authentik        |
| Radarr      | https://radarr.balssh.com    | Authentik        |
| Prowlarr    | https://prowlarr.balssh.com  | Authentik        |
| Bazarr      | https://subtitles.balssh.com | Authentik        |
| qBittorrent | https://torrent.balssh.com   | Authentik        |
| AdGuard     | https://adguard.balssh.com   | Authentik        |

To add an app: give it a service in a stack, then a `@name host name.{$DOMAIN}` + `handle` block in
`stacks/proxy/conf/Caddyfile`, then `docker exec caddy caddy reload --config /etc/caddy/Caddyfile`.
No DNS changes needed thanks to the wildcard.

## Download behaviour

- **Indexers** live in Prowlarr and sync to Sonarr/Radarr. Its sync profile *Standard* sets **minimum seeders = 10**;
  among releases of the same quality the best-seeded one wins. Cloudflare-protected sites use the
  `flaresolverr` tag (FlareSolverr proxy).
- **Decluttarr** checks every 10 min and removes torrents stalled (no seeds) for 1 hour, failed ones, and ones stuck
  fetching metadata, plus orphans (torrents no Sonarr/Radarr queue tracks, with their files; tag a manual
  torrent `Keep` in qBittorrent to protect it). For stalled/failed ones Sonarr/Radarr blocklist the release and search again.
- **Bazarr** fetches English + Romanian subtitles (profile *English + Romanian*, default for all series/movies),
  using subtitles embedded in the file first. Bazarr's *allowed hosts* must include `subtitles.<DOMAIN>` and `bazarr`.

## Day-to-day

```sh
docker compose pull && docker compose build --pull caddy && docker compose up -d   # update everything
docker compose logs -f <service>
```

Back up `/srv/appdata` and `.env`; everything else can be rebuilt from this repo.
