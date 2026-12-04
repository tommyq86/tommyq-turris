#!/bin/sh
# Verify /srv is mounted from the dedicated USB flash drive (UCI fstab entry for /srv, btrfs LABEL=srv).
#
# /srv holds tommyq data on turris (activity data, planner data, backups). It
# lives on a USB 3.0 flash drive mounted via UCI fstab. If the drive drops off
# (disconnect / power glitch), /srv falls back to the SD-card root filesystem,
# which is small and NOT where the data belongs — silent data-loss risk for new
# writes. This check alerts via the Turris notification system (email) so it
# can be re-seated.
#
# Runs from cron. Uses Turris' own create_notification (NOT notify.py).
# State file prevents re-notifying every run while it stays disconnected.

STATE="/tmp/.srv_mount_alerted"
BOOT_GRACE=300   # s: block-mount mounts /srv ~15 s after boot; do not judge before that

# Expected filesystem: the UUID of the UCI fstab mount with target /srv (the same entry that mounts
# it), so a re-formatted drive needs no change here. Fallback: the btrfs label "srv".
# (A UUID hard-coded here went stale once the drive was re-formatted: blkid found nothing, the
# check failed on every boot and sent a false alert after each reboot.)
srv_uuid=""
i=0
while t=$(uci -q get "fstab.@mount[$i].target"); do
    if [ "$t" = "/srv" ]; then srv_uuid=$(uci -q get "fstab.@mount[$i].uuid"); break; fi
    i=$((i + 1))
done
if [ -n "$srv_uuid" ]; then
    want_dev=$(blkid -U "$srv_uuid" 2>/dev/null)
else
    want_dev=$(blkid -L srv 2>/dev/null)
fi

# Source device currently backing /srv (e.g. /dev/sda or /dev/mmcblk0p1).
srv_dev=$(awk '$2=="/srv"{print $1}' /proc/mounts | tail -1)

if [ -n "$srv_dev" ] && [ "$srv_dev" = "$want_dev" ]; then
    # Healthy: /srv is on the flash drive. Clear any prior alert state.
    rm -f "$STATE"
    exit 0
fi

# Not mounted from the flash drive → alert once (until it recovers).
# Right after boot the mount may still be pending: wait for the grace period.
up=$(cut -d. -f1 /proc/uptime)
[ "$up" -lt "$BOOT_GRACE" ] && exit 0
[ -f "$STATE" ] && exit 0
touch "$STATE"

create_notification -s error \
    "/srv NENÍ na USB flashce! Data /srv (aktivity, data planneru, zálohy) mají běžet z USB disku (LABEL=srv), ale /srv je teď na '${srv_dev:-nic}' místo '${want_dev:-USB}'. Flashka se nejspíš odpojila — zkontroluj a znovu připoj, jinak hrozí zaplnění SD karty a ztráta nových zápisů." \
    "/srv is NOT on the USB flash drive! /srv data (activities, planner data, backups) must run from the USB disk (LABEL=srv), but /srv is currently on '${srv_dev:-none}' instead of '${want_dev:-USB}'. The drive likely disconnected — re-seat it, otherwise the SD card may fill up and new writes be lost."

/usr/bin/notifier
