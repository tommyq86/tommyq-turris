#!/bin/sh
# tommyq: runs after every TurrisOS update (updater hook_postupdate). Installed by
# `deploy.sh scripts` as /etc/updater/hook_postupdate/60_tommyq.sh.
#
# An update re-installs stock files that undo our customisations - above all the lighttpd configs
# that need Turris' own web authentication (80-*.conf, 50-turris-auth.conf): with them active
# lighttpd does not start and the whole web is down (9.1.5 -> 9.1.6, 2026-12-04; the router also
# updates itself, so this can happen unattended). So re-apply them right here, with
# post-update-restore.sh. Named 60_ so it runs BEFORE 95_schnapps.sh: the automatic post-update
# snapshot then already holds the fixed state. It must never fail or hang the update.
[ "$ROOT_DIR" = "/" ] || exit 0

SCRIPT=/srv/tommyq/scripts/post-update-restore.sh
CONFD=/etc/lighttpd/conf.d

run() {
    echo "tommyq post-update hook:"
    if [ -x "$SCRIPT" ]; then
        timeout 120 "$SCRIPT"
    else
        # /srv (USB drive) not mounted or scripts not deployed: do the one thing that matters.
        echo "  $SCRIPT missing - minimal fallback"
        for f in "$CONFD"/50-turris-auth.conf "$CONFD"/80-*.conf; do
            [ -f "$f" ] || continue
            mv -f "$f" "$f.disabled" && echo "  disabled $(basename "$f")"
        done
        if lighttpd -t -f /etc/lighttpd/lighttpd.conf >/dev/null 2>&1; then
            /etc/init.d/lighttpd restart >/dev/null 2>&1 && echo "  lighttpd restarted"
        else
            echo "  lighttpd configuration is INVALID - run deploy.sh lighttpd"
        fi
    fi
}

out=$(run 2>&1)
echo "$out"
echo "$out" | logger -t tommyq-postupdate
exit 0
