-- tommyq: every local customisation of the TurrisOS updater in ONE file.
-- Kept in git, deployed by `deploy.sh system` to /etc/updater/conf.d/tommyq.lua
-- (it replaces the former no-foris.lua, which `deploy.sh system` removes from the router).
-- The updater applies it on every update (the router also updates itself); removed packages
-- show up as "Request not satisfied to install package: ..." warnings in the update log - that is
-- expected. Details and the reasoning: README, section "Updater: packages we add / remove".

-- === Added =====================================================================================
Install('etherwake')   -- Wake-on-LAN helper used by `wol` (tommyq-bash)

-- lighttpd modules our own configs use. The updater keeps a package only while something requests
-- it: these came in as dependencies of the Turris web UIs removed below, so removing those made the
-- updater drop them too (2026-12-04: lighttpd-mod-auth / -authn_pam went, the sport admin PAM
-- fallback was silently ignored). Request them explicitly - keep in sync with
-- `install_lighttpd_modules` in deploy.sh.
Install('lighttpd-mod-alias', 'lighttpd-mod-auth', 'lighttpd-mod-authn_pam', 'lighttpd-mod-cgi',
        'lighttpd-mod-openssl', 'lighttpd-mod-proxy', 'lighttpd-mod-redirect', 'lighttpd-mod-setenv')

-- === Removed (the "blacklist") =================================================================
-- Foris / reForis web interface (replaced by our dashboard; managed over SSH / the assistant).
Uninstall('foris-controller', 'foris-ws', 'reforis', { priority = 60 })

-- Turris web UIs that need Turris' own web authentication (the lighttpd configs 80-*.conf use
-- var.turris_auth_scriptname). That auth is disabled on purpose, so with these packages installed
-- lighttpd does not start after an update (9.1.5 -> 9.1.6 took the whole web down). Nothing else
-- depends on them; the CLI tools (schnapps, turris-diagnostics) stay.
--   turris-diagnostics-web   web UI of the diagnostics        (80-diagnostics.conf)
--   turris-snapshots-web     web UI of the schnapps snapshots (80-snapshots.conf)
--   turris-webapps-luci      LuCI entry on the Turris "webapps" start page (80-luci.conf)
Uninstall('turris-diagnostics-web', 'turris-snapshots-web', 'turris-webapps-luci', { priority = 60 })

-- DO NOT remove `turris-webapps`: it owns /etc/lighttpd/conf.d/90-turris-root.conf, which makes
-- lighttpd run as root (server.username := ""). The CGIs (wol.cgi reads a 0600 Portainer file)
-- and the proxies rely on that.

-- === Optional: LuCI (NOT active - uncomment to also remove it) =================================
-- LuCI is not usable here anyway: 80-luci.conf is parked (*.disabled) and /cgi-bin/luci is not
-- executed (a request returns the script's source, not a login page). Nothing outside this set
-- depends on it (checked with `opkg whatdepends`). Untested - after enabling run `pkgupdate`
-- once by hand and check `lighttpd -t -f /etc/lighttpd/lighttpd.conf`.
-- Uninstall('luci', 'luci-light', 'luci-base', 'luci-ssl-openssl', 'luci-theme-bootstrap',
--           'luci-mod-admin-full', 'luci-mod-dashboard', 'luci-mod-network', 'luci-mod-status',
--           'luci-mod-system', 'luci-proto-ipv6', 'luci-proto-ppp', 'luci-app-commands',
--           'luci-app-firewall', 'luci-app-package-manager', 'luci-i18n-base-cs',
--           'luci-i18n-commands-cs', 'luci-i18n-firewall-cs', 'luci-i18n-package-manager-cs',
--           'rpcd-mod-luci', 'liblucihttp', 'liblucihttp-ucode', { priority = 60 })
