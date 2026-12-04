#!/usr/bin/env bash
# Deploy lighttpd configurations to Turris router
# Usage: deploy-lighttpd.sh [root@turris]

set -euo pipefail

TURRIS_HOST="${1:-root@turris}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIGS_DIR="$SCRIPT_DIR/configs"

# ------------------------------------------------------------
# Helpers (consistent with main deploy.sh)
# ------------------------------------------------------------
ssh_exec() {
    ssh "$TURRIS_HOST" "$@"
}

scp_to() {
    scp "$1" "$TURRIS_HOST:$2"
}

echo "Deploying lighttpd configurations to $TURRIS_HOST..."

# Clean up legacy configs. Only remove configs that this repo owns and will
# re-deploy below — the sport config (99-tommyq-30-sport.conf) is owned and
# deployed separately by tommyq-sport/deploy.sh, so it must NOT be removed here.
echo "  Cleaning up old configurations..."
# 49-tommyq-no-auth.conf reset fastcgi.server against Turris web auth (50-turris-auth.conf); that
# came with reForis, which is removed (system/tommyq.lua), and without mod_fastcgi the line only
# produced "unknown config-key: fastcgi.server".
ssh_exec "rm -f /etc/lighttpd/conf.d/99-ca-cert.conf /etc/lighttpd/conf.d/49-tommyq-no-auth.conf"
for conf in "$CONFIGS_DIR"/*.conf; do
    ssh_exec "rm -f /etc/lighttpd/conf.d/$(basename "$conf")"
done

# Copy config files (skip *.template — only generated *.conf is deployed)
for conf in "$CONFIGS_DIR"/*.conf; do
    filename=$(basename "$conf")
    echo "  Copying $filename..."
    scp_to "$conf" "/etc/lighttpd/conf.d/"
done

# Test configuration before restarting. `lighttpd -t` only checks the syntax: a directive of a
# module that is not installed (e.g. auth.require without lighttpd-mod-auth) is NOT an error there,
# lighttpd starts and silently ignores it - that is how the sport admin PAM gate vanished after an
# update (2026-12-04). `-tt` loads the modules and prints "unknown config-key" for such lines:
# treat every one of them as a failure.
echo "Testing lighttpd configuration..."
if ! ssh_exec 'out=$(lighttpd -tt -f /etc/lighttpd/lighttpd.conf 2>&1) || { echo "$out" | grep -v "openssl library"; exit 1; }
               keys=$(echo "$out" | grep -o "unknown config-key: [^ ]*" | sort -u)
               [ -z "$keys" ] && { echo "Syntax OK, all directives known"; exit 0; }
               echo "Directives of modules that are not installed (lighttpd would ignore them):"; echo "$keys" | sed "s/^/  /"; exit 2'; then
    echo "✗ lighttpd configuration check FAILED - lighttpd was not restarted." >&2
    echo "  Missing module? ./deploy.sh lighttpd installs them (install_lighttpd_modules)." >&2
    exit 1
fi

# Restart lighttpd
echo "Restarting lighttpd..."
ssh_exec "/etc/init.d/lighttpd restart"

echo "✓ Deployment complete"
