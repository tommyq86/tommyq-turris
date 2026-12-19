#!/usr/bin/env bash
# Deploy Turris configuration and scripts
# Usage: deploy.sh [components...] [--host HOST]
# Components: lighttpd, scripts, dashboard, cgi, system, all (default), nas (explicit only)
#
# Note: sport service (activity + brouter + garage) is deployed separately
# from tommyq-sport — run `~/Systém/tommyq-sport/deploy.sh`.

set -euo pipefail

TURRIS_HOST="root@turris"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
COMPONENTS=()

# Role -> host name (tommyq_host) and config file lookup (tommyq_conf: ~/.tommyq/<owner>/<file> or the old flat
# ~/.tommyq/<file>). lib/ holds vendored copies of tommyq-bash/common/{config,hosts}.sh: edit them there and run
# tommyq-python/system/sync_vendored.py.
# shellcheck source=lib/hosts.sh
source "$SCRIPT_DIR/lib/hosts.sh"

# ------------------------------------------------------------
# Logging & Helpers
# ------------------------------------------------------------
log() {
    echo "[$(date +'%F %T')] $*"
}

ssh_exec() {
    ssh "$TURRIS_HOST" "$@"
}

scp_to() {
    scp "$1" "$TURRIS_HOST:$2"
}

scp_dir_to() {
    scp -r "$1" "$TURRIS_HOST:$2"
}

ensure_dir() {
    ssh_exec "mkdir -p $1"
}

# Host name of the NAS: $NAS_HOST, else role "nas" in [hosts] of ~/.tommyq/shared/hosts.toml (or the old config.toml;
# TOMMYQ_CONFIG overrides the file), else nas.local. No machine name lives in the repo.
nas_host() {
    if [[ -n "${NAS_HOST:-}" ]]; then echo "$NAS_HOST"; return; fi
    tommyq_host nas
}

install_python_module_if_missing() {
    local module="$1"
    ssh_exec "python3 -c 'import $module' 2>/dev/null" || {
        local path
        path=$(python3 -c "import $module, os; print(os.path.dirname($module.__file__))")
        scp_dir_to "$path" "/usr/lib/python3.11/site-packages/"
        log "Installed Python module: $module"
    }
}

# Ensure a set of lighttpd modules is installed (idempotent, single opkg pass).
# Each lighttpd-mod-* package drops its own /etc/lighttpd/conf.d/*.conf that
# registers the module via `server.modules += (...)`.
install_lighttpd_modules() {
    local modules=("$@")
    local pkgs=""
    for m in "${modules[@]}"; do
        pkgs="$pkgs lighttpd-mod-$m"
    done

    # Compute the set of missing packages remotely, then install in one call.
    ssh_exec "
        installed=\$(opkg list-installed | cut -d' ' -f1)
        missing=''
        for p in $pkgs; do
            echo \"\$installed\" | grep -qx \"\$p\" || missing=\"\$missing \$p\"
        done
        if [ -n \"\$missing\" ]; then
            echo \"  Installing lighttpd modules:\$missing\"
            opkg update >/dev/null 2>&1 || true
            opkg install \$missing
        else
            echo '  All required lighttpd modules already installed'
        fi
    "
}

update_cron() {
    local pattern="$1"
    local entry="$2"

    local tmp
    tmp=$(mktemp)

    ssh_exec "crontab -l 2>/dev/null" > "$tmp" || true

    # Current line matching the pattern (if any). The pattern is treated as a
    # regex (extended) so callers can match on parts of the command line, the
    # same way the sport deploy.sh does.
    local current
    current=$(grep -E "$pattern" "$tmp" || true)

    if [[ "$current" == "$entry" ]]; then
        # Already present and identical — nothing to do
        rm -f "$tmp"
        return
    fi

    # Remove any existing line(s) matching the pattern, then append the
    # current entry. This makes the update a "replace" instead of
    # "insert-if-missing", so changed schedules/paths/args get applied.
    local new
    new=$(mktemp)
    grep -Ev "$pattern" "$tmp" > "$new" || true
    echo "$entry" >> "$new"

    scp_to "$new" "/tmp/newcron"
    ssh_exec "crontab /tmp/newcron"
    log "Cron updated: $entry"

    rm -f "$tmp" "$new"
}

# ------------------------------------------------------------
# Parse arguments
# ------------------------------------------------------------
while [[ $# -gt 0 ]]; do
    case "$1" in
        -h|--help)
            if [[ "${LANG:-}" =~ ^cs ]]; then
                cat << EOF
$(basename "$0") - Nasadí konfiguraci a skripty na Turris router

Použití:
    $(basename "$0") [komponenty...] [--host HOST]

Komponenty:
    lighttpd    Lighttpd moduly, konfigurace a reverse proxy
    scripts     Shell skripty (/srv/tommyq/scripts/)
    dashboard   Webový dashboard (/www/tommyq/)
    cgi         CGI pro dashboard (/srv/tommyq/cgi/, wol.cgi + wol.conf)
    system      DNS, kresd, dnsmasq, hosts, CA certifikát
    nas         Trigger skript zálohy na NAS (~/Scripts/, jen na výslovné zadání; NAS_HOST přepíše roli nas)
    all         Vše kromě nas (výchozí, pokud není zadána žádná komponenta)

Volby:
    --host HOST   SSH host (výchozí: root@turris)
    -h, --help    Zobrazí tuto nápovědu

Příklady:
    $(basename "$0")                    # nasadí vše
    $(basename "$0") lighttpd           # jen lighttpd
    $(basename "$0") dashboard --host root@192.168.2.1

Poznámka: sport service (activity + brouter + garage) se nasazuje samostatně
    z tommyq-sport: ~/Systém/tommyq-sport/deploy.sh
EOF
            else
                cat << EOF
$(basename "$0") - Deploys configuration and scripts to Turris router

Usage:
    $(basename "$0") [components...] [--host HOST]

Components:
    lighttpd    Lighttpd modules, configs and reverse proxy
    scripts     Shell scripts (/srv/tommyq/scripts/)
    dashboard   Web dashboard (/www/tommyq/)
    cgi         Dashboard CGI (/srv/tommyq/cgi/, wol.cgi + wol.conf)
    system      DNS, kresd, dnsmasq, hosts, CA certificate
    nas         Backup trigger script on the NAS (~/Scripts/, only when named; NAS_HOST overrides role nas)
    all         Everything except nas (default if no component specified)

Options:
    --host HOST   SSH host (default: root@turris)
    -h, --help    Show this help message

Examples:
    $(basename "$0")                    # deploy everything
    $(basename "$0") lighttpd           # only lighttpd
    $(basename "$0") dashboard --host root@192.168.2.1

Note: sport service (activity + brouter + garage) is deployed separately
    from tommyq-sport: ~/Systém/tommyq-sport/deploy.sh
EOF
            fi
            exit 0
            ;;
        --host)
            TURRIS_HOST="$2"
            shift 2
            ;;
        lighttpd|scripts|dashboard|cgi|system|nas|all)
            COMPONENTS+=("$1")
            shift
            ;;
        sport|activity|brouter|garage)
            echo "Error: '$1' is no longer deployed from tommyq-turris." >&2
            echo "Use: ~/Systém/tommyq-sport/deploy.sh $1" >&2
            exit 1
            ;;
        *)
            echo "Unknown argument: $1 (use --help for usage)"
            exit 1
            ;;
    esac
done

# Default to all if no components specified
if [[ ${#COMPONENTS[@]} -eq 0 ]] || [[ " ${COMPONENTS[*]} " == *" all "* ]]; then
    COMPONENTS=(lighttpd scripts dashboard cgi system)
fi

# Check if component is requested
has_component() {
    [[ " ${COMPONENTS[*]:-} " == *" $1 "* ]]
}

echo "=== Turris Deployment ==="
echo "Target: $TURRIS_HOST"
echo "Components: ${COMPONENTS[*]}"
echo ""

# --- LIGHTTPD ---
if has_component lighttpd; then
    echo "▸ Deploying lighttpd..."

    # Install required modules (idempotent). tommyq configs use:
    #   proxy    - reverse proxy (SmartHome, media/tools, brouter API)
    #   redirect - HTTP->HTTPS, sport shortcut redirects
    #   alias    - dashboard, ca.crt, sport static paths
    #   openssl  - HTTPS/TLS
    #   auth     - sport admin authentication
    #   authn_pam- PAM backend for sport admin auth
    #   cgi      - sport.cgi / brouter cgi
    #   setenv   - custom request headers on proxied services
    # NB: sport service is deployed from tommyq-sport, but its lighttpd config
    #     relies on these modules, so they are installed here.
    install_lighttpd_modules proxy redirect alias openssl auth authn_pam cgi setenv

    # Disable conflicting Turris configs
    # mv -f: after a TurrisOS update the stock file is back next to an older *.disabled copy; it must
    # be parked again, otherwise lighttpd fails on var.turris_auth_scriptname (see post-update-restore.sh).
    ssh_exec "cd /etc/lighttpd/conf.d && for f in 50-turris-auth.conf 80-*.conf; do [ -f \$f ] && mv -f \$f \$f.disabled; done || true"

    # Loading screen for NAS-hosted services (server.errorfile-prefix points here):
    # the same page answers 500, 502, 503 and 504.
    ensure_dir "/srv/tommyq/errors"
    scp_to "$SCRIPT_DIR/errors/status-503.html" "/srv/tommyq/errors/status-503.html"
    ssh_exec "cd /srv/tommyq/errors && for c in 500 502 504; do cp -f status-503.html status-\$c.html; done"

    cd "$SCRIPT_DIR/lighttpd"
    ./deploy-lighttpd.sh "$TURRIS_HOST"

    # Restart lighttpd
    ssh_exec "/etc/init.d/lighttpd enable && /etc/init.d/lighttpd restart"
    echo "  ✓ Lighttpd deployed and restarted"
    echo ""
fi

# --- SCRIPTS ---
if has_component scripts; then
    echo "▸ Deploying scripts..."
    ensure_dir "/srv/tommyq/scripts/"

    # turris-backup.sh reads the NAS login (NAS_SSH, optional BACKUP_DIR) from backup.conf on
    # the router. Not in git: deployed from ~/.tommyq/turris/backup.conf (see scripts/backup.conf.example).
    # Done BEFORE the scripts so the new script never runs without its config.
    ensure_dir "/srv/tommyq/config/"
    if [ -f "$(tommyq_conf backup.conf)" ]; then
        scp_to "$(tommyq_conf backup.conf)" "/srv/tommyq/config/backup.conf"
        ssh_exec "chmod 600 /srv/tommyq/config/backup.conf"
        echo "  backup.conf"
    elif ! ssh_exec "test -f /srv/tommyq/config/backup.conf"; then
        echo "  ✗ ~/.tommyq/turris/backup.conf not found and none on the router — turris-backup.sh would fail" >&2
        echo "    (copy scripts/backup.conf.example to ~/.tommyq/turris/backup.conf and edit it)" >&2
        exit 1
    fi

    for script in "$SCRIPT_DIR/scripts"/*.sh; do
        filename=$(basename "$script")

        # srv-mount-check has its own dedicated location
        if [ "$filename" = "srv-mount-check.sh" ]; then
            continue
        fi
        # The backup trigger runs on the NAS (component `nas`), not on the router
        if [ "$filename" = "nas-trigger-turris-backup.sh" ]; then
            continue
        fi

        echo "  $filename"
        scp_to "$script" "/srv/tommyq/scripts/"
        ssh_exec "chmod +x /srv/tommyq/scripts/$filename"
    done

    # Stale copies of the NAS-only trigger script (old name + new name) do not belong on the router
    ssh_exec "rm -f /srv/tommyq/scripts/leo-trigger-turris-backup.sh /srv/tommyq/scripts/nas-trigger-turris-backup.sh"

    # Memory monitor
    echo "  memory-monitor.sh -> /usr/local/bin/"
    scp_to "$SCRIPT_DIR/scripts/turris-mem-monitor.sh" "/usr/local/bin/memory-monitor.sh"
    ssh_exec "chmod +x /usr/local/bin/memory-monitor.sh"
    update_cron "memory-monitor" \
        "*/5 * * * * /usr/local/bin/memory-monitor.sh"

    # kresd-watchdog
    update_cron "kresd-watchdog" \
        "*/5 * * * * /srv/tommyq/scripts/kresd-watchdog.sh >/dev/null 2>&1"

    # new device alert
    update_cron "turris-new-device-alert" \
        "*/5 * * * * /srv/tommyq/scripts/turris-new-device-alert.sh >/dev/null 2>&1"

    # /srv USB flash-drive mount check — alert if /srv drops off the USB disk
    # (falls back to SD) so it can be re-seated before the SD fills up.
    echo "  srv-mount-check.sh -> /root/scripts/"
    ensure_dir "/root/scripts/"
    scp_to "$SCRIPT_DIR/scripts/srv-mount-check.sh" "/root/scripts/srv-mount-check.sh"
    ssh_exec "chmod +x /root/scripts/srv-mount-check.sh"

    update_cron "srv-mount-check" \
        "*/5 * * * * /root/scripts/srv-mount-check.sh >/dev/null 2>&1"

    # TurrisOS updater hook: after every (also the automatic) update it runs
    # post-update-restore.sh, which re-applies what the update undoes (stock lighttpd configs that
    # keep lighttpd from starting, the kresd init patch). 60_ = before the 95_schnapps snapshot.
    echo "  updater hook -> /etc/updater/hook_postupdate/60_tommyq.sh"
    ensure_dir "/etc/updater/hook_postupdate"
    scp_to "$SCRIPT_DIR/system/updater-hook-postupdate.sh" "/etc/updater/hook_postupdate/60_tommyq.sh"
    ssh_exec "chmod +x /etc/updater/hook_postupdate/60_tommyq.sh"

    echo "  ✓ Scripts deployed"
    echo ""
fi

# --- DASHBOARD ---
if has_component dashboard; then
    echo "▸ Deploying dashboard..."
    ensure_dir "/www/tommyq"
    scp_dir_to "$SCRIPT_DIR/www/." "/www/tommyq/"
    echo "  ✓ Dashboard deployed"
    echo ""
fi

# --- CGI (dashboard helpers) ---
if has_component cgi; then
    echo "▸ Deploying CGI..."
    ensure_dir "/srv/tommyq/cgi /srv/tommyq/config"
    for cgi in "$SCRIPT_DIR/cgi"/*.cgi; do
        filename=$(basename "$cgi")
        echo "  $filename"
        scp_to "$cgi" "/srv/tommyq/cgi/$filename"
        ssh_exec "chmod +x /srv/tommyq/cgi/$filename"
    done
    # wol.cgi reads the MAC and address of the NAS (nas=, nas_ip=) from wol.conf — same
    # `name=MAC` format as the `wol` helper. Kept out of git: deployed from ~/.tommyq/bash/wol.conf.
    if [ -f "$(tommyq_conf wol.conf)" ]; then
        scp_to "$(tommyq_conf wol.conf)" "/srv/tommyq/config/wol.conf"
        ssh_exec "chmod 644 /srv/tommyq/config/wol.conf"
        echo "  wol.conf"
    else
        echo "  ! ~/.tommyq/bash/wol.conf not found — wol.cgi can't wake the NAS until it is deployed"
    fi
    # wol.cgi starts on-demand services (iventoy, jdownloader, filezilla, calibre) through the
    # Portainer API, like docker_manager.py. It reuses ~/.tommyq/python/portainer.toml (holds
    # Portainer credentials — kept out of git, root-only on the router; lighttpd runs as root).
    if [ -f "$(tommyq_conf portainer.toml)" ]; then
        scp_to "$(tommyq_conf portainer.toml)" "/srv/tommyq/config/portainer.toml"
        ssh_exec "chmod 600 /srv/tommyq/config/portainer.toml"
        echo "  portainer.toml"
    else
        echo "  ! ~/.tommyq/python/portainer.toml not found — wol.cgi can't start on-demand services until it is deployed"
    fi
    echo "  ✓ CGI deployed"
    echo ""
fi

# --- NAS (backup trigger script; run by the NAS Task Scheduler, not on the router) ---
if has_component nas; then
    NAS_DEPLOY_HOST="$(nas_host)"
    NAS_SCRIPTS_DIR="${NAS_SCRIPTS_DIR:-Scripts}"    # relative to the NAS user's home
    echo "▸ Deploying NAS trigger script to $NAS_DEPLOY_HOST:$NAS_SCRIPTS_DIR ..."
    ssh "$NAS_DEPLOY_HOST" "mkdir -p '$NAS_SCRIPTS_DIR'"
    # Synology: the SFTP subsystem is unusable for scp, use the legacy protocol (-O)
    scp -O "$SCRIPT_DIR/scripts/nas-trigger-turris-backup.sh" "$NAS_DEPLOY_HOST:$NAS_SCRIPTS_DIR/nas-trigger-turris-backup.sh"
    ssh "$NAS_DEPLOY_HOST" "chmod +x '$NAS_SCRIPTS_DIR/nas-trigger-turris-backup.sh'"
    echo "  ✓ $NAS_SCRIPTS_DIR/nas-trigger-turris-backup.sh"
    echo "    Point the NAS Task Scheduler task at it. A previous leo-trigger-turris-backup.sh copy is left untouched."
fi

# --- SYSTEM ---
if has_component system; then
    echo "▸ Deploying system configurations..."
    # Site-specific files are not in git (see .gitignore): create them from the *.example files.
    for f in kresd-custom.conf hosts dnsmasq-local-domains.conf; do
        if [ ! -f "$SCRIPT_DIR/system/$f" ]; then
            echo "  ✗ system/$f is missing (not in git) — copy system/$f.example to system/$f and edit it" >&2
            exit 1
        fi
    done
    ensure_dir "/etc/updater/conf.d /etc/kresd"

    # All our updater customisations (packages added / removed) live in one file; the former
    # no-foris.lua is replaced by it.
    scp_to "$SCRIPT_DIR/system/tommyq.lua" "/etc/updater/conf.d/tommyq.lua"
    ssh_exec "rm -f /etc/updater/conf.d/no-foris.lua"
    echo "  ✓ Updater config"

    scp_to "$SCRIPT_DIR/system/kresd-custom.conf" "/etc/kresd/custom.conf"
    # Idempotent: only commit if the value actually changes
    ssh_exec "
        cur=\$(uci -q get resolver.kresd.include_config || echo '')
        if [ \"\$cur\" != '/etc/kresd/custom.conf' ]; then
            uci set resolver.kresd=kresd
            uci set resolver.kresd.include_config='/etc/kresd/custom.conf'
            uci commit resolver
        fi
    "
    echo "  ✓ Knot Resolver config"

    # Fix kresd init script - prevent empty line in hints.tmp (idempotent sed)
    ssh_exec "grep -q 'echo \"\" > \\\$HINTS_CONFIG' /etc/init.d/kresd && sed -i 's/echo \"\" > \\\$HINTS_CONFIG/> \\\$HINTS_CONFIG/' /etc/init.d/kresd || true"
    echo "  ✓ Knot Resolver init script patch"

    scp_to "$SCRIPT_DIR/system/hosts" "/etc/hosts"
    echo "  ✓ Hosts file"

    ensure_dir "/etc/dnsmasq.d"
    scp_to "$SCRIPT_DIR/system/dnsmasq-local-domains.conf" "/etc/dnsmasq.d/local-domains.conf"
    # Idempotent: only commit if dnsmasq port differs
    ssh_exec "
        cur=\$(uci -q get dhcp.@dnsmasq[0].port || echo '')
        if [ \"\$cur\" != '0' ]; then
            uci set dhcp.@dnsmasq[0].port='0'
            uci commit dhcp
        fi
    "
    echo "  ✓ Dnsmasq local domains"

    # Clean up unnecessary UCI domain entries
    ssh_exec "
for i in \$(seq 0 20); do
  uci delete dhcp.@domain[0] 2>/dev/null || break
done
uci commit dhcp
" 2>/dev/null || true
    echo "  ✓ UCI domains cleaned"

    # DNS rebinding exception for plex.direct (idempotent)
    ssh_exec "
uci get dhcp.@dnsmasq[0].rebind_domain 2>/dev/null | grep -q plex.direct || { uci add_list dhcp.@dnsmasq[0].rebind_domain='plex.direct'; uci commit dhcp; }
"
    echo "  ✓ plex.direct rebind exception"

    # Disable IPv6 RA/DHCPv6 — no upstream IPv6 (WAN proto has no IPv6).
    # Stops odhcpd spamming "No default route present, setting ra_lifetime to 0!".
    # Idempotent: only commit + restart if something actually changes.
    ssh_exec "
changed=0
for net in lan guest_turris; do
    uci -q get dhcp.\$net >/dev/null || continue
    [ \"\$(uci -q get dhcp.\$net.ra)\" != 'disabled' ]     && { uci set dhcp.\$net.ra='disabled'; changed=1; }
    [ \"\$(uci -q get dhcp.\$net.dhcpv6)\" != 'disabled' ] && { uci set dhcp.\$net.dhcpv6='disabled'; changed=1; }
    uci -q get dhcp.\$net.ra_flags >/dev/null && { uci -q delete dhcp.\$net.ra_flags; changed=1; }
done
if [ \"\$changed\" = 1 ]; then
    uci commit dhcp
    /etc/init.d/odhcpd restart
fi
"
    echo "  ✓ IPv6 RA/DHCPv6 disabled (no upstream IPv6)"

    # CA certificate
    if ! ssh_exec "test -f /www/ca.crt"; then
        ssh_exec "curl -fsSL https://developers.cloudflare.com/ssl/static/origin_ca_rsa_root.pem -o /www/ca.crt"
        echo "  ✓ CA certificate installed"
    else
        echo "  ✓ CA certificate exists"
    fi

    # Restart DNS services
    ssh_exec "/etc/init.d/resolver restart"
    ssh_exec "/etc/init.d/dnsmasq restart"
    echo "  ✓ DNS services restarted"
    echo ""
fi

# --- VERIFY ---
echo "=== Deployment Complete ==="
echo ""
echo -n "  Lighttpd: "
ssh_exec "/etc/init.d/lighttpd status" && echo "✓ running" || echo "⚠ not running"
echo -n "  Assistant: "
ssh_exec "/etc/init.d/assistant status 2>/dev/null" && echo "✓ running" || echo "⚠ not installed/running"
