# tommyq-turris

Configuration and scripts for Turris MOX router.

## Quick Links

- [Setup Documentation](docs/setup.md)
- [Lighttpd Configuration](lighttpd/)
- [Scripts](scripts/)
- [System Configuration](system/)
- [Web Dashboard](www/)
- [Dashboard CGI (Wake-on-LAN)](cgi/)
- [Loading screen for NAS services](errors/)

## Structure

```
├── deploy.sh                  # Main deployment script
├── lighttpd/
│   ├── configs/
│   │   ├── 99-tommyq-00-base.conf          # Base domain, HTTP redirect, SmartHome proxy, sport redirects, /cgi/ alias, loading screen for NAS services
│   │   ├── 99-tommyq-10-media.conf         # Media Services (Plex, Seerr, *arr, Calibre-Web, Audiobookshelf)
│   │   └── 99-tommyq-20-tools.conf         # Tools & Downloading (DSM, File Station, Drive, qBit, etc.)
│   └── deploy-lighttpd.sh              # Lighttpd-only deployment
├── www/                       # Services dashboard (deployed to /www/tommyq/)
│   ├── index.html             # Dashboard page (service icons via dashboard-icons + Iconify MDI CDN)
│   ├── logo.png               # Dashboard header logo
│   └── carbon.png             # Dashboard background
├── cgi/                       # Deployed to /srv/tommyq/cgi/ (served at https://tommyq.cz/cgi/)
│   └── wol.cgi                # Wake-on-LAN for the NAS + on-demand start of services via Portainer (loading screen + sport planner button), LAN-only
├── errors/
│   └── status-503.html        # Loading screen for NAS services (→ /srv/tommyq/errors/status-{500,502,503,504}.html)
├── scripts/                   # Deployed to /srv/tommyq/scripts/
│   ├── turris-backup.sh              # Backup Turris to Synology NAS
│   ├── nas-trigger-turris-backup.sh  # Trigger backup from the NAS
│   ├── turris-mem-monitor.sh         # Memory monitoring (RAM/SWAP)
│   ├── turris-new-device-alert.sh    # New device notification
│   ├── srv-mount-check.sh            # Alert if /srv drops off its USB flash drive (→ SD fallback)
│   ├── pre-update-backup.sh          # Pre-TurrisOS update backup
│   ├── post-update-restore.sh        # Post-TurrisOS update restore
│   ├── safe-reboot.sh                # Safe reboot (clear updater flags)
│   └── kresd-watchdog.sh             # Monitoring and restart kresd on failure
├── system/
│   ├── kresd-custom.conf.example   # Knot Resolver - local domain overrides (copy to kresd-custom.conf, git-ignored)
│   ├── dnsmasq-local-domains.conf.example  # Dnsmasq local domain resolution (copy, git-ignored)
│   ├── hosts.example          # Custom hosts file (copy to hosts, git-ignored)
│   ├── dnsmasq.conf.example   # DNS configuration (legacy reference)
│   ├── tommyq.lua             # Updater config: packages we add / remove (→ /etc/updater/conf.d/tommyq.lua)
│   └── updater-hook-postupdate.sh  # TurrisOS updater hook → /etc/updater/hook_postupdate/60_tommyq.sh
└── docs/
    └── setup.md               # Setup documentation
```

**Site-specific files** (`system/hosts`, `system/kresd-custom.conf`, `system/dnsmasq-local-domains.conf`) are not in git: copy the
`*.example` files, edit them (machine names, addresses, domain) and `deploy.sh system` installs them. The deploy aborts with a
hint when one of them is missing.

**Note:** The sport service (`sport.tommyq.cz` — activity, planner, garage) lives entirely in the
[tommyq-sport](https://github.com/tommyq86/tommyq-sport) repository, including its lighttpd config
(`99-tommyq-30-sport.conf`). It is deployed separately via `~/Systém/tommyq-sport/deploy.sh`.
This repo only installs the lighttpd modules the sport config relies on (via `deploy.sh lighttpd`).

**Note:** DNS configuration is managed via Knot Resolver (`/etc/kresd/custom.conf`). Local domains (`*.tommyq.cz`) resolve to `192.168.2.1`.

**LAN clients must use the router's DNS** (otherwise `*.tommyq.cz` resolves to Cloudflare and the connection leaves the LAN):
the DHCP server hands out `192.168.2.1` only, and the firewall redirects every LAN DNS query to another resolver to the router
(`Force-DNS-to-router`, UCI `firewall.force_dns`) and refuses DNS-over-TLS to the internet (`Block-DoT-from-LAN`). Google Home /
Chromecast ask `8.8.8.8` by themselves; since 2026-12-19 the router answers them. Not deployed from this repo — manage it with
`turris_manager firewall force-dns on|off|status` (tommyq-python). DoH (HTTPS) cannot be blocked: turn off *secure DNS* in the
browser and *Private DNS* in Android. Check: `dig @8.8.8.8 file.tommyq.cz` must answer `192.168.2.1`.

**VPN clients** (OpenVPN server of TurrisOS, `10.111.111.0/24`, UDP 1194) get the same treatment by what the server pushes
(`openvpn.server_turris.push` in UCI, not deployed from this repo): `route 192.168.2.0 255.255.255.0`,
`dhcp-option DNS 10.111.111.1` and `dhcp-option DOMAIN tommyq.cz`. The client asks the router for `*.tommyq.cz`
(→ `192.168.2.1`, through the tunnel) and keeps its own DNS for everything else — a split DNS, so `*.tommyq.cz` no longer
goes through Cloudflare from the VPN (2026-12-24; before, the push was the route only and e.g. *panther* resolved
`audiobookshelf.tommyq.cz` over `8.8.8.8` to Cloudflare). NetworkManager's OpenVPN plugin (Linux, systemd-resolved) applies it by itself;
check with `resolvectl status tun0` (DNS `10.111.111.1`, domain `tommyq.cz`) and `resolvectl query x.tommyq.cz`. The change needs a
new connection (`/etc/init.d/openvpn restart` on the router disconnects the clients for ~1–2 min). Revert:
`uci del_list openvpn.server_turris.push='dhcp-option DNS 10.111.111.1'` (same for `DOMAIN`), `uci commit openvpn`, restart.
Behind the tunnel lighttpd sees the clients as `10.111.111.x`, not as LAN: `wol.cgi` (LAN only) answers 403 and the sport
admin-by-network does not apply (same as before, when they arrived from Cloudflare); add `10.111.111.0/24` to `lan_cidr`
(`wol.conf`) and to the networks of `accounts.json` if the VPN should count as home.

**Ad blocking** is done at the upstream resolver, not locally (the router is short on RAM): the active
upstream profile is `resolver.common.forward_custom` — `52_dns4eu_noads` (DNS4EU "Protective + ad
blocking", DNS-over-TLS, `noads.joindns4.eu`) when filtering is on, `00_odvr-cznic` (CZ.NIC, no
filtering) when off. Both profiles ship with TurrisOS in `/etc/resolver/dns_servers/` (the hostname
must match the server certificate — a made-up name like `protective-adblocking.joindns4.eu` is
rejected by the TLS check). The switch is the *AdBlock* device in the
[assistant](https://github.com/tommyq86/tommyq-assistant) (Google Home / `smarthome_manager`), or by hand:
`uci set resolver.common.forward_custom='52_dns4eu_noads'; uci commit resolver; /etc/init.d/resolver restart`.
`turris_manager adblock upstream adguard|dns4eu|cznic` (tommyq-python) does the same with a DNS check and rollback;
for AdGuard (`dns.adguard.com`, DoT) it first writes the profile `/etc/resolver/dns_servers/60_adguard.conf`, which
TurrisOS does not ship. The assistant's AdBlock device knows only `52_dns4eu_noads` / `00_odvr-cznic`.

## Deployment

### Selective deployment (recommended)

```bash
./deploy.sh <components...> [--host root@turris]
```

Components:
- `lighttpd` — modules (auto-installed via opkg), configs, reverse proxy, loading screen for NAS services
  (`errors/` → `/srv/tommyq/errors/`); restarts lighttpd
- `scripts` — shell scripts to `/srv/tommyq/scripts/` (+ memory monitor, kresd-watchdog, new-device-alert, srv-mount-check cron,
  and the TurrisOS updater post-update hook `/etc/updater/hook_postupdate/60_tommyq.sh`)
- `dashboard` — web dashboard (`/www/tommyq/`)
- `cgi` — dashboard CGI to `/srv/tommyq/cgi/` (+ `~/.tommyq/bash/wol.conf` → `/srv/tommyq/config/wol.conf`)

**Config files on the workstation:** `deploy.sh` finds `backup.conf` (`~/.tommyq/turris/`), `wol.conf` (`~/.tommyq/bash/`) and
`portainer.toml` (`~/.tommyq/python/`) through `tommyq_conf` and the old flat `~/.tommyq/<file>` too, and takes the NAS
host name from `~/.tommyq/shared/hosts.toml` (role `nas`, else the old `config.toml`). The router side stays flat:
everything lives in `/srv/tommyq/config/`, and `/root/.tommyq` is a symlink to it (created by tommyq-sport's `deploy.sh`). `lib/{config,hosts}.sh` are copies of tommyq-bash's `common/`: edit them there and run
`tommyq-python/system/sync_vendored.py`.
- `system` — DNS, kresd, dnsmasq, hosts, CA cert, kresd init script fix (restarts DNS services)
  (also installs the updater package list `tommyq.lua`, see *Updater: packages we add / remove*)

The sport service (activity, planner, garage) is deployed separately from
[tommyq-sport](https://github.com/tommyq86/tommyq-sport): `~/Systém/tommyq-sport/deploy.sh`.

Examples:
```bash
./deploy.sh lighttpd           # deploy lighttpd modules + configs
./deploy.sh scripts            # deploy scripts + cron jobs
./deploy.sh dashboard          # deploy web dashboard
./deploy.sh cgi                # deploy dashboard CGI (wol.cgi) + wol.conf + portainer.toml
./deploy.sh system --host root@192.168.2.1
```

### Complete deployment

```bash
./deploy.sh                    # no arguments = deploy all components
```

### Lighttpd configuration only

```bash
cd lighttpd
./deploy.sh [root@turris]
```

## Sport Service

The sport service (`sport.tommyq.cz` — activity viewer, route planner, bike garage)
is fully owned by the [tommyq-sport](https://github.com/tommyq86/tommyq-sport) repository:
frontend, CGI, Python code, its lighttpd config (`99-tommyq-30-sport.conf`) and deployment.

Deploy it with:
```bash
~/Systém/tommyq-sport/deploy.sh          # activity + planner + garage + lighttpd config
```

This Turris repo only provides the shared infrastructure the sport config depends on:
lighttpd modules (`auth`, `cgi`, `authn_pam`, `proxy`, `setenv`, …), the base config
(`var.nas_ip`, HTTP→HTTPS, `sport.tommyq.cz` routing) and DNS. Install/refresh them with
`./deploy.sh lighttpd`.

## Docker on the NAS

Reverse proxy routes requests to Docker containers running on the NAS (Synology). Notable containers:

- **BRouter** (`ghcr.io/abrensch/brouter`, port 17777) — offline routing engine for cycling. OSM segments for Central Europe, profiles: gravel, trekking, fastbike. API proxied through lighttpd at `tommyq.cz/brouter`.

## Related Repositories

- [tommyq-sport](https://github.com/tommyq86/tommyq-sport) - Cycling activities (Bryton CLI, Strava, import)
- [tommyq-assistant](https://github.com/tommyq86/tommyq-assistant) - SmartHome assistant service
- [tommyq-bash](https://github.com/tommyq86/tommyq-bash) - Universal bash scripts
- [tommyq-python](https://github.com/tommyq86/tommyq-python) - Python utilities

## Services

All services are available via HTTPS with Cloudflare Origin CA certificate:

- `https://tommyq.cz` - Services dashboard
- `https://sport.tommyq.cz/activity/` - Sport activities (token required)
- `https://sport.tommyq.cz/planner/` - Gravel route planner (BRouter routing API proxy na <nas>:17777)
- `https://sport.tommyq.cz/garage/` - Bike garage
- `https://portainer.tommyq.cz` - Docker management
- `https://actual.tommyq.cz` - Accounting
- `https://grocy.tommyq.cz` - Grocy (household / stock management, NAS port 9111)
- `https://dozzle.tommyq.cz` - Docker logs viewer
- `https://holyarrs.tommyq.cz` - HollyArrs (the NAS, port 6262)
- `https://calibre.tommyq.cz` - Calibre-Web (e-knihy, port 8083)
- `https://audiobookshelf.tommyq.cz` - Audiobookshelf (audioknihy, port 13378)
- `https://filezilla.tommyq.cz` - FTP client (KasmVNC)
- `https://jdownloader.tommyq.cz` - Download manager
- `https://qbittorrent.tommyq.cz` - Torrent client
- `https://download.tommyq.cz` - Synology Download Station
- `https://plex.tommyq.cz` - Media server
- `https://dsm.tommyq.cz` - Synology DSM
- `https://file.tommyq.cz` - Synology File Station (the NAS, port 7000)
- `https://drive.tommyq.cz` - Synology Drive web portal (the NAS, port 10002). The Drive sync clients use the NAS's own
  port `6690` (not HTTP, not proxied): in the LAN enter the NAS address in the client, not `drive.tommyq.cz` (resolves to the router)
- `https://iventoy.tommyq.cz` - iVentoy (PXE boot, on the NAS; WebUI via nginx sidecar on port 26001 → 26000; on demand)
- `https://photos.tommyq.cz` - Synology Photos (the NAS, port 5080)

### Dashboard (`www/index.html`)

HollyArrs replaced the *arr stack: Radarr, Sonarr, Lidarr and Seerr (containers, lighttpd proxies and tiles) were
removed 2026-12-15. The **Download Station** tile is *commented out* in `www/index.html` (`Download Station skryta`);
to bring it back, delete its `<!--` / `-->` lines and `./deploy.sh dashboard` (its `download.` proxy still exists).
Prowlarr and FlareSolverr were removed 2026-12-23 (HolyArrs searches the sites directly). iVentoy is in *Management*, HollyArrs in *Media*.

## Wake-on-LAN (the NAS) and the loading screen

Almost every service runs on **the NAS**, which sleeps when idle. Instead of a bare
`503` the service shows a **loading screen** (`errors/status-503.html`, deployed to
`/srv/tommyq/errors/` as `status-500/502/503/504.html`; lighttpd `server.errorfile-prefix` in
`99-tommyq-00-base.conf`). It applies to every `*.tommyq.cz` vhost except `sport` (its CGI/tile/
BRouter errors must stay plain for API clients) and `plex` (has its own fallback to app.plex.tv),
so new NAS services are covered automatically.

The page runs in the visitor's browser and:
- polls its own URL until the service stops answering 500/502/503/504 (500 too: while a
  container starts, lighttpd answers 500 when the backend accepts the connection and drops it),
  then reloads itself,
- asks `/cgi/wol.cgi` whether the NAS is up; if it sleeps it **sends Wake-on-LAN** (repeated every
  45 s while the NAS stays down) — so it works the same from the dashboard, a bookmark or a typed URL,
- shows the progress (💤 NAS sleeping → NAS up → service; the page shows these in Czech, using the NAS display name from `nas_label`, default "NAS"),
- once the NAS is up but the service stays silent, **asks the CGI to start the service** through Portainer
  (`POST ?start=<subdomain>`, on-demand services only — see below), then keeps polling. If the service
  still does not answer after 3 min it says so (for a service that is not on-demand: it is probably not
  running on the NAS; for an on-demand one: the start did not help, check it in Portainer).

Outside the LAN the CGI answers 403: the page then just keeps polling and never wakes anything.
A sleeping NAS is detected in ~3 s (`Host is unreachable`), so the loading screen appears quickly.

`cgi/wol.cgi` (Python, no root, no `etherwake`):

| Request | Result |
|---|---|
| `GET ?status` | `{"up", "nas", "routing", "ip", "label"}` — `nas`: the NAS is alive (SSH port 22, up long before Docker); `label`: its display name (`nas_label`, default "NAS"); `routing`: BRouter + tile server accept connections (`routing_ports`, default `17777,12347`) |
| `POST ?wake` | sends the magic packet, `{"sent": true}` |
| `POST ?start=<svc>` | starts an on-demand service on the NAS via the Portainer API (like `docker_manager.py start` / `stack start`): `{"state": "started"\|"running"}`; `404` for anything not in the allowlist, `502` while Portainer is not up yet |

### On-demand services (started by the loading screen)

Some services are kept **stopped** to save resources on the NAS and are started only when somebody opens them.
Flow: the visitor opens `https://<svc>.tommyq.cz` → the container is down, lighttpd answers 502/503 → the loading
screen shows → the NAS is woken if needed → once the NAS is up the page calls `POST /cgi/wol.cgi?start=<svc>` → the CGI starts
the service through the **Portainer API** (the same calls `docker_manager.py start` / `stack start` make) → the page
keeps polling and reloads when the service answers.

| Subdomain | What the CGI starts | Notes |
|---|---|---|
| `filezilla` | container `filezilla` (stack `download`) | |
| `calibre` | container `calibre-web` (stack `media-automation`) | `restart: "no"`: the stack's health monitor restarts stopped containers with any other policy, which would undo the on-demand stop. Stays down after a NAS reboot until somebody opens it. `calibre_manager add --restart-web` only restarts it when it is running |
| `jdownloader` | container `jdownloader2` (stack `download`) | |
| `iventoy` | **stack** `pxe` (iVentoy + its nginx front `iventoy-web`) | an inactive stack has no containers (Portainer removes them on stop), so the whole stack is started; PXE then starts by itself in ~3 s. **PXE boot only works while the stack is running**, i.e. after the UI has been opened. `docker_manager stack update/redeploy pxe` keep it stopped (`--start` to keep it running). Details: *iVentoy (PXE)* below |

- **Allowlist:** `start_<subdomain>=container:<name>|stack:<name>` in `wol.conf` (the four above are built in).
  Anything else answers `404` and the loading screen stops trying — so e.g. `dozzle` can never be started this way.
  `502` means Portainer is not up yet (the NAS has just booted); the page retries every 30 s.
- **Idempotent:** an already running container / active stack answers `{"state": "running"}` and nothing is touched.
- **Credentials:** the CGI logs in to Portainer with `/srv/tommyq/config/portainer.toml` (`[portainer]` url, username,
  password, endpoint_id). `./deploy.sh cgi` copies it from `~/.tommyq/python/portainer.toml` — the same file `docker_manager.py`
  uses — with mode `600` (lighttpd runs as root on the router). It is not in git. Anyone controlling the router can
  therefore control Docker on the NAS; that is the same trust level as the SSH keys the router already has.
- **Restart policy:** on-demand containers use `restart: unless-stopped`, which is what you want — a container
  stopped by hand is *not* restarted after the NAS reboots, while the others come back by themselves.
- **No automatic stop:** nothing stops these services when they are idle; stop them by hand
  (`docker_manager.py stop filezilla`, `stack stop iventoy`) or add your own idle job. Do not add a service to the
  allowlist unless it is safe for anyone on the LAN to start it.
- **Stay stopped:** `filezilla`, `jdownloader2` and `calibre-web` are under the compose profile `on-demand` in the `download` stack, so
  `stack update` / `stack redeploy` / `docker_manager update -a` never start them (`compose up` without profiles skips
  them) — verified. Without the profile `compose up` started them a few seconds after every stack update. To refresh
  their image use `docker_manager recreate <name> --pull` (compose does not update profiled services).
- Adding another on-demand service: add `start_<subdomain>=…` to `wol.conf` (or the `DEFAULTS` in `cgi/wol.cgi`),
  `./deploy.sh cgi`, and stop the container/stack. The loading screen already covers every `*.tommyq.cz` vhost.

Secrets of the Docker stacks (Filezilla / qBittorrent passwords, Watchtower e-mail password, `MAPY_API_KEY`) are kept
in the Portainer **stack environment**, not in compose text — see *Stack environment variables & secrets* in the
[tommyq-python README](https://github.com/tommyq86/tommyq-python) (`docker_manager.py stack update -e`).

- **LAN only** (`lan_cidr`, default `192.168.2.0/24`); other callers get 403. A POST also
  needs an `Origin` of `tommyq.cz` / `*.tommyq.cz`. CORS (`Access-Control-Allow-Origin: *`) is set by
  lighttpd for `/cgi/wol.cgi` only (`99-tommyq-00-base.conf`, `set-response-header`); the CGI adds none —
  a second header would break it. TurrisOS used to add it globally (turris-webapps ≤ 9.1.5) and dropped it
  in 9.1.6, which silently broke the loading screen's wake-up and the planner button until it was set here.
- The packet goes to the **directed broadcast** `192.168.2.255`, not `255.255.255.255`: on
  the router the latter follows the default route and leaves via the WAN port (verified
  with `tcpdump`), so the NAS would never receive it.
- Config `/srv/tommyq/config/wol.conf` (from `~/.tommyq/bash/wol.conf`, not in git): same
  `name=MAC` format as the `wol` helper on the desktop — `nas=aa:bb:cc:dd:ee:ff` (the NAS) and
  `nas_ip=<address>` are required; the MAC is used for `?wake`, the address for the status check.
  Optional keys: `nas_label`, `nas_broadcast`, `nas_alive_port`, `routing_ports`, `lan_cidr`, `start_<subdomain>`,
  `portainer_conf` (path of the Portainer credentials file). Unknown keys are ignored.
- The sport planner's NAS wake button (layer control, admin only) calls this same CGI.

### iVentoy (PXE)

`https://iventoy.tommyq.cz` is the admin WebUI of iVentoy (network boot of the ISO collection on the NAS; the
Portainer stack `pxe`, defined in [tommyq-docker](https://github.com/tommyq86/tommyq-docker)
`stacks/pxe.yml`; full description in the tommyq-python README).

What the router does for it:
- **Proxy to port 26001** (nginx `iventoy-web` in the stack), not 26000. The iVentoy web server only reads the
  first TCP segment of a request; lighttpd forwards an HTTP/2 POST body as a separate segment, so the WebUI's JSON
  calls arrived without a body (empty values, UI switching to Chinese). nginx reassembles the request.
- **`server.stream-request-body = 2`** in the vhost (`99-tommyq-20-tools.conf`): the WebUI ISO upload is one POST
  of the whole ISO. Without streaming lighttpd buffers it in `server.upload-dirs` = `/tmp`, a ~240 MB tmpfs in RAM,
  and the upload fails after a few percent (`write() temp-file /tmp/lighttpd-upload-… failed: No space left on
  device` in `/var/log/lighttpd/error.log`). Verified with a 600 MB upload: ~19 MB/s, `/tmp` unchanged.
  Any other vhost that takes large *uploads* needs the same setting; **downloads** are covered for every `*.tommyq.cz`
  vhost except sport by one block in `99-tommyq-00-base.conf` (`server.stream-response-body = 2`): without it lighttpd buffers the
  whole response in the same `/tmp`, and a download of ~150 MB or more broke (audiobook download from audiobookshelf,
  2026-12-25: `write() temp-file … No space left on device`). Verified with a temporary vhost that sent 400 MB through the proxy.
- **DHCP:** iVentoy runs as ProxyDHCP next to the router's DHCP server. The router must **not** send DHCP options
  66/67 (`dhcp.lan.dhcp_option` is only `6,192.168.2.1`; the old `66,192.168.2.4` / `67,netboot.xyz.kpxe` were
  removed). PXE clients get their IP from the router and the boot file from iVentoy, only while the stack runs.
- **On demand:** the stack is stopped normally; the loading screen starts it (`?start=iventoy` → `stack:pxe`).

## CA Certificate

Cloudflare Origin CA certificate is available at:
- `http://192.168.2.1/ca.crt`
- `http://router.local/ca.crt` (with local DNS)

Installation on clients:
```bash
# Linux
sudo install-cert  # from tommyq-bash

# Windows
Install-Certificate  # from tommyq-pwsh
```

### Certificate Rotation

The origin keypair is a Cloudflare Origin CA cert for `*.tommyq.cz` + apex,
**valid until 2040-11-14** — so rotation is only needed on key compromise or a
DR rebuild of the router. The private key lives ONLY on the router filesystem
(not in any repo); keep an off-repo backup.

Where it lives / who reads it:
- `/etc/ssl/certs/turris_combined.pem` — key+cert concatenated; lighttpd serves
  it for tommyq.cz **and all subdomains** (sport., portainer., …).
- `/etc/ssl/certs/turris.crt` + `/etc/ssl/private/turris.key` — split pair for
  the assistant service on `:3443` (same keypair, easy to forget).
- `/www/ca.crt` — the public Origin CA **root** (not the leaf), served over HTTP
  for LAN clients. Stable — do NOT touch on a leaf rotation.

Clients and how they trust:
- **PowerShell / Bash** trust the Origin CA **root** via the system store →
  a leaf rotation does NOT affect them (nothing to do).
- **Android (tommyq-health-sync)** pins the **leaf** cert as a trust anchor
  (`app/src/main/res/raw/turris_origin.pem`). It MUST be updated + the app
  rebuilt on every rotation, or it breaks on the LAN. (Pinning the root instead
  is NOT a fix: that RSA root expires 2029-08-15, earlier than the leaf — see
  the comment in `network_security_config.xml`.)

Runbook:
```bash
# 1. New cert+key from Cloudflare dashboard: SSL/TLS -> Origin Server ->
#    Create Certificate. Save new.crt and new.key. (cloudflare_manager.py does
#    NOT do this — it has no Origin CA API.)

# 2. Deploy the server keypair on turris (ssh root@turris):
cat new.key new.crt > /etc/ssl/certs/turris_combined.pem   # order: key then cert
chmod 0600 /etc/ssl/certs/turris_combined.pem
#    If the assistant :3443 pair is rotated too:
cp new.crt /etc/ssl/certs/turris.crt
cp new.key /etc/ssl/private/turris.key && chmod 0600 /etc/ssl/private/turris.key

# 3. Validate + restart:
lighttpd -t -f /etc/lighttpd/lighttpd.conf
/etc/init.d/lighttpd restart
/etc/init.d/assistant restart        # only if the :3443 cert changed

# 4. /www/ca.crt — leave unchanged (Origin CA root is stable).

# 5. Android app (REQUIRED — else the app fails TLS on the LAN):
cp new.crt ~/Systém/tommyq-health-sync/app/src/main/res/raw/turris_origin.pem
cd ~/Systém/tommyq-health-sync && ./build_and_install.sh

# 6. Back up new.key / turris_combined.pem OFF-repo (DR: post-update-restore.sh
#    restores configs + /www/ca.crt but NOT the private key).
```

Rotation checklist: turris_combined.pem · turris.crt+turris.key (assistant) ·
Android pem + rebuild · `lighttpd -t` + restart · off-repo key backup.

## Maintenance

### TurrisOS Update

**BEFORE update:**
```bash
ssh turris '/srv/tommyq/scripts/pre-update-backup.sh'
```

**AFTER update:**
```bash
ssh turris '/srv/tommyq/scripts/post-update-restore.sh'
# If configuration is missing:
cd ~/Systém/tommyq-turris && ./deploy.sh
```

What the script does (and why it matters): an update re-installs stock files that undo our customisations.
- **lighttpd:** the stock `80-*.conf` (diagnostics, snapshots) and `50-turris-auth.conf` need Turris' own
  web authentication (`var.turris_auth_scriptname`), which is disabled here on purpose. With them active
  lighttpd **does not start** — the whole web (dashboard, proxies, sport) is down, and it would not come
  back after the reboot the updater asks for either. This happened on 9.1.5 → 9.1.6 (2026-12-04: the
  package post-install logged `lighttpd.conf validation failed`). The script parks those files again
  (`*.disabled`), validates the config (`lighttpd -t`) and (re)starts lighttpd. `deploy.sh lighttpd` does the
  same (it overwrites an older `*.disabled` copy).
- **Knot Resolver:** a `knot-resolver` upgrade replaces `/etc/init.d/kresd` and drops our patch (empty line
  in `hints.tmp`); the script re-applies it and checks that DNS answers.
- Also: tommyq lighttpd configs present, assistant service, scripts dir, CA cert, service status.

Run it **right after the update and again after the reboot**. The router updates itself too
(`/etc/cron.d/updater`, autorun with approvals), so if the web is down after an update, run this first.

**Automatic: updater hook.** Because updates can run unattended, `deploy.sh scripts` also installs
`system/updater-hook-postupdate.sh` as `/etc/updater/hook_postupdate/60_tommyq.sh`. TurrisOS runs
everything in that directory at the end of every update (manual `pkgupdate` or automatic), so the hook
calls `post-update-restore.sh` by itself — the lighttpd configs are parked, the kresd patch re-applied and
lighttpd (re)started before anybody notices. Details:
- Named `60_` so it runs **before** `95_schnapps.sh`: the automatic post-update snapshot already holds the
  fixed state.
- Output goes to the updater's console and to syslog (`logread | grep tommyq-postupdate`).
- It never fails or hangs the update (`exit 0`, the script is wrapped in `timeout 120`) and does nothing
  for other roots (`[ "$ROOT_DIR" = "/" ] || exit 0`, like the stock hooks).
- If `post-update-restore.sh` is missing (e.g. `/srv`, the USB drive, is not mounted), a minimal fallback
  only parks the stock lighttpd configs and restarts lighttpd.
- Verified 2026-12-04 on the router by re-activating the stock `80-*.conf` (lighttpd config invalid) and
  running the hook the way the updater does (`ROOT_DIR=/`): main branch, fallback branch and the
  `ROOT_DIR` guard all behave as described. First real run: 2026-12-04, `pkgupdate --batch` that applied
  `tommyq.lua` — the hook ran between `20_update_alternatives.sh` and `95_schnapps.sh` as intended.
  Note: it restarts lighttpd only when it parked a config or lighttpd is down; after an update that
  (re)installs lighttpd modules run `/etc/init.d/lighttpd restart` so the running server loads them.
- The hook directory belongs to the updater package; our file lives next to the stock ones and is not
  removed by updates. Remove it with `rm /etc/updater/hook_postupdate/60_tommyq.sh`.

### Updater: packages we add / remove

`system/tommyq.lua` is the only place where our changes to the TurrisOS package set live
(`deploy.sh system` installs it as `/etc/updater/conf.d/tommyq.lua` and removes the former
`no-foris.lua`). It is applied by every update, also the automatic ones. Removed packages
make the update log warn `Request not satisfied to install package: …` — expected.

| | Packages | Why |
|---|---|---|
| `Install` | `etherwake` | `wol` helper |
| `Install` | `lighttpd-mod-{alias,auth,authn_pam,cgi,openssl,proxy,redirect,setenv}` | modules our configs use (same list as `install_lighttpd_modules` in `deploy.sh`). The updater keeps a package only while something requests it — `auth` / `authn_pam` / `libpam` were only dependencies of the Turris web UIs, so removing those took them too (2026-12-04: the sport admin PAM fallback was silently ignored, `auth.require` → *unknown config-key*). Requested explicitly since |
| `Uninstall` | `foris-controller`, `foris-ws`, `reforis` | reForis is not used (dashboard + SSH + assistant) |
| `Uninstall` | `turris-diagnostics-web`, `turris-snapshots-web`, `turris-webapps-luci` | their `80-*.conf` need Turris web auth (disabled here): with them installed lighttpd does not start after an update. Nothing depends on them; the CLI tools (`schnapps`, `turris-diagnostics`) stay |
| **keep** | `turris-webapps` | owns `90-turris-root.conf` → lighttpd runs as **root** (`server.username := ""`); the CGIs (a 0600 Portainer file) and the proxies rely on it |
| optional | LuCI (`luci*`, `rpcd-mod-luci`, `liblucihttp*`) | commented out in the file. LuCI is unusable here anyway (`80-luci.conf` parked, `/cgi-bin/luci` is not executed — it returns the script's source). Untested |

Applied 2026-12-04 (`pkgupdate --batch`): removed the three web UIs plus their dependencies `turris-bootstrap-theme`,
`lighttpd-mod-fastcgi`, `libpam`, `lighttpd-mod-auth`, `lighttpd-mod-authn_pam`; the last three came back with the
explicit `Install` on the next run. `49-tommyq-no-auth.conf` (it reset `fastcgi.server` against the Turris web
auth of reForis) was removed then — without mod_fastcgi it only caused a misleading *unknown config-key* warning.
Now `lighttpd -tt` must print **no** *unknown config-key* at all; one means a module our config needs is missing.
`deploy.sh lighttpd` (and tommyq-sport's `deploy.sh lighttpd`) fail on it, `post-update-restore.sh` / the updater
hook warn about it — plain `lighttpd -t` would not notice (it only checks the syntax).

Checked with `opkg whatdepends` / `opkg files` on 9.1.6. Apply a change with `pkgupdate --batch` on the router
(a pre-update snapshot is taken automatically; roll back with `schnapps rollback`), then run
`post-update-restore.sh`. When changing the list, look for packages that own files our config uses
(`opkg search <file>`) — that is how `turris-webapps` turned out to be required.

### Port forwarding (firewall)

Router UCI `firewall` redirects (WAN → LAN). Not deployed from the repo, kept in `/etc/config/firewall`. Managed with
`turris_manager firewall` from tommyq-python (`status`, `forward`, `open`, `disable`, `remove`; each change is checked
and rolled back automatically unless confirmed):

| Name | WAN port | → | Notes |
|---|---|---|---|
| `qBittorrent` | `50000` tcp+udp | `192.168.2.4:50000` | BitTorrent, uTP and DHT all use this one port. The container publishes `50000/tcp+udp` (stack `download`) and `qBittorrent.conf` has `Session\Port=50000` — all three must match. |
| `Plex` | `32400` tcp | `192.168.2.4:32400` | |
| `DCS Server/Client` | `10308` | `192.168.2.3:10308` | |

2026-12-13: the old `BT` (`16881/tcp`), `DHT` (`6881/udp`) and `DownloadStation` (`15801`) rules were removed — they
were leftovers of Synology Download Station and pointed at ports nothing listened on (qBittorrent listened on 6881
inside the container but only `50000` was published). Check with `nft list ruleset | grep 'dport 50000'` (counters).
2026-12-15: `webproxy-http` (WAN `80` → router `:8080`, nothing listened there — a Sentinel minipot leftover, so plain
HTTP from the internet failed) and the disabled `webproxy-https` (`443` → `:3443`) were removed. The router's own
`80`/`443` (lighttpd) stay open from the WAN by the stock rules.

### Configuration Backup

```bash
# On Turris
/srv/tommyq/scripts/turris-backup.sh

# Trigger from the NAS (cron)
~/Systém/tommyq-turris/scripts/nas-trigger-turris-backup.sh
```

The NAS login is **not in the repo**: `turris-backup.sh` reads `NAS_SSH` (`user@host` or an ssh alias) and an
optional `BACKUP_DIR` (relative to that user's home, default `turris-backup`) from
`/srv/tommyq/config/backup.conf`. Create `~/.tommyq/turris/backup.conf` from `scripts/backup.conf.example`;
`deploy.sh scripts` installs it on the router (before the scripts, and aborts if neither exists). The
trigger script keeps its last-run stamp in `$HOME/.turris-backup-last` (override with `LAST_BACKUP_FILE`).

### Memory Monitoring

```bash
ssh turris '/srv/tommyq/scripts/turris-mem-monitor.sh'
```

### Safe Reboot After Update

```bash
ssh turris '/srv/tommyq/scripts/safe-reboot.sh'
```

This script clears updater flags before reboot to prevent the updater from reinstalling updates.
