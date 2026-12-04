#!/bin/sh
# Post-update restore script for Turris
# Run this AFTER TurrisOS update

# Help
if [ "$1" = "--help" ] || [ "$1" = "-h" ]; then
    if echo "$LANG" | grep -q "^cs"; then
        cat << EOF
$(basename "$0") - Kontrola a obnova po aktualizaci TurrisOS

Použití:
    $(basename "$0") [volby]

Volby:
    -h, --help    Zobrazí tuto nápovědu

Popis:
    Spusť PO aktualizaci TurrisOS
    Zkontroluje a obnoví služby, konfigurace a certifikáty
EOF
    else
        cat << EOF
$(basename "$0") - Check and restore after TurrisOS update

Usage:
    $(basename "$0") [options]

Options:
    -h, --help    Show this help message

Description:
    Run AFTER TurrisOS update
    Checks and restores services, configs and certificates
EOF
    fi
    exit 0
fi

echo "=== Post-Update Restore ==="

CONFD=/etc/lighttpd/conf.d
CHANGED=0

# 1. A TurrisOS update re-installs the stock lighttpd configs that need Turris' own web
#    authentication (50-turris-auth.conf, 80-*.conf). Here that auth is disabled on purpose and
#    the variable they use (var.turris_auth_scriptname) is no longer defined, so with them active
#    lighttpd refuses to start - also after the reboot the updater asks for. Park them again;
#    mv -f because an older *.disabled copy usually exists (the update brought a newer one).
echo "1. Disabling stock Turris lighttpd configs..."
for f in "$CONFD"/50-turris-auth.conf "$CONFD"/80-*.conf; do
    [ -f "$f" ] || continue
    mv -f "$f" "$f.disabled" && echo "  ✓ disabled $(basename "$f")" && CHANGED=1
done
[ "$CHANGED" -eq 1 ] || echo "  ✓ nothing to disable"

# 2. The knot-resolver package replaces /etc/init.d/kresd, which drops the patch that stops an
#    empty line landing in hints.tmp (same fix as `deploy.sh system`).
echo -e "\n2. Knot Resolver init script patch..."
if grep -q 'echo "" > \$HINTS_CONFIG' /etc/init.d/kresd; then
    sed -i 's/echo "" > \$HINTS_CONFIG/> \$HINTS_CONFIG/' /etc/init.d/kresd
    echo "  ✓ re-applied (takes effect at the next kresd restart)"
else
    echo "  ✓ already patched"
fi
if pidof kresd >/dev/null && nslookup example.com 127.0.0.1 >/dev/null 2>&1; then
    echo "  ✓ DNS resolver answers"
else
    echo "  ⚠ DNS resolver is not answering - check: /etc/init.d/resolver restart; logread | grep kresd"
fi

# 3. lighttpd: the config must be valid, otherwise it will not start (now or after a reboot).
echo -e "\n3. lighttpd..."
if lighttpd -t -f /etc/lighttpd/lighttpd.conf >/dev/null 2>&1; then
    echo "  ✓ configuration valid"
    # Directives of modules that are not installed are only warnings (lighttpd ignores them and
    # starts) - e.g. an update that dropped lighttpd-mod-auth silently disabled auth.require.
    keys=$(lighttpd -tt -f /etc/lighttpd/lighttpd.conf 2>&1 | grep -o "unknown config-key: [^ ]*" | sort -u)
    if [ -n "$keys" ]; then
        echo "  ⚠ directives of missing modules (IGNORED by lighttpd):"
        echo "$keys" | sed "s/^/      /"
        echo "    Fix: cd ~/Systém/tommyq-turris && ./deploy.sh lighttpd   (installs the modules), and check system/tommyq.lua"
    else
        echo "  ✓ all directives known (modules present)"
    fi
    if [ "$CHANGED" -eq 1 ] || ! pidof lighttpd >/dev/null; then
        /etc/init.d/lighttpd enable
        /etc/init.d/lighttpd restart >/dev/null 2>&1
        sleep 2
        if pidof lighttpd >/dev/null; then echo "  ✓ (re)started"; else echo "  ⚠ FAILED to start - logread | grep lighttpd"; fi
    fi
else
    echo "  ⚠ lighttpd configuration is INVALID (it would not start):"
    lighttpd -t -f /etc/lighttpd/lighttpd.conf 2>&1 | grep -v "openssl library" | head -5
    echo "  Fix: cd ~/Systém/tommyq-turris && ./deploy.sh lighttpd"
fi

# 4. Our lighttpd configs (deployed by `deploy.sh lighttpd`; 30-sport by tommyq-sport/deploy.sh).
echo -e "\n4. Checking tommyq lighttpd configs..."
MISSING=0
for conf in 99-tommyq-00-base.conf 99-tommyq-10-media.conf 99-tommyq-20-tools.conf 99-tommyq-30-sport.conf; do
    if [ ! -f "$CONFD/$conf" ]; then
        echo "  ⚠ Missing: $conf"
        MISSING=1
    fi
done
if [ $MISSING -eq 1 ]; then
    echo -e "\n⚠ Some configs missing. Run from the desktop:"
    echo "  cd ~/Systém/tommyq-turris && ./deploy.sh lighttpd   # sport: ~/Systém/tommyq-sport/deploy.sh"
else
    echo "  ✓ All configs present"
fi

# 5. Assistant service
echo -e "\n5. Restoring assistant service..."
/etc/init.d/assistant enable
/etc/init.d/assistant start

# 6. Scripts
echo -e "\n6. Checking scripts..."
if [ ! -d "/root/scripts" ]; then
    echo "  ⚠ /root/scripts/ missing. Run from the desktop:"
    echo "  cd ~/Systém/tommyq-turris && ./deploy.sh scripts"
else
    echo "  ✓ Scripts directory exists"
fi

# 7. CA cert
echo -e "\n7. Checking CA certificate..."
if [ ! -f "/www/ca.crt" ]; then
    echo "  ⚠ CA cert missing, downloading..."
    curl -s -o /www/ca.crt https://developers.cloudflare.com/ssl/static/origin_ca_rsa_root.pem
    echo "  ✓ CA cert restored"
else
    echo "  ✓ CA cert present"
fi

# 8. Service status
echo -e "\n8. Service status:"
echo -n "  Lighttpd: "
/etc/init.d/lighttpd status
echo -n "  Assistant: "
/etc/init.d/assistant status

echo -e "\n✓ Post-update check complete (reboot if the updater asked for it, then run this again)"
