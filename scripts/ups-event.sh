#!/usr/bin/env bash
# upssched's CMDSCRIPT on pve (docs/ups.md): a push per power event, and the
# on-battery timeout that shuts the host down.
#
#   ups-event.sh <event>      events are the names in upssched.conf
#   UPS_EVENT_DRY_RUN=1 ...   print instead of sending or shutting down
#
# Runs as root (upsmon's RUN_AS_USER), which notify.py needs for
# /etc/homelab/ntfy.env and `upsmon -c fsd` needs to signal upsmon.
#
# During a cut the router may be dark too, so the push can fail; notify.py
# retries for 180 s and the result goes to the journal. Never exits non-zero:
# upssched has nothing useful to do with a failure.
set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
UPS="${UPSNAME:-ups@localhost}"
DRY="${UPS_EVENT_DRY_RUN:-}"
export HOMELAB_NOTIFY_ENV="${HOMELAB_NOTIFY_ENV:-/etc/homelab/ntfy.env}"

state() {
    timeout 5 upsc "$UPS" 2>/dev/null | awk -F': ' '
        $1 == "battery.charge"  { c = $2 }
        $1 == "battery.runtime" { r = $2 }
        $1 == "ups.load"        { l = $2 }
        END { if (c != "") printf "Battery %s%%, about %d min left at %s%% load.", c, r / 60, l
              else printf "upsc could not read the UPS." }'
}

case "${1:-}" in
    onbatt)   title="UPS on battery";          msg="Mains power is out. pve shuts down after 10 min on battery." ;;
    online)   title="UPS back on mains";       msg="Shutdown timer cancelled." ;;
    lowbatt)  title="UPS battery low";         msg="upsmon shuts pve down now." ;;
    fsd)      title="UPS forced shutdown";     msg="pve is shutting down; the UPS cuts its outlets 60 s later and turns them on when mains returns." ;;
    shutdown) title="pve shutting down";       msg="Ordered by upsmon." ;;
    replbatt) title="UPS battery needs replacing"; msg="The UPS failed its battery test." ;;
    commbad|nocomm) title="UPS unreachable";   msg="upsmon cannot read the UPS: check the USB cable. pve will NOT shut down on a power cut until this clears." ;;
    commok)   title="UPS reachable again";     msg="" ;;
    onbatt-timeout) title="UPS: 10 min on battery"; msg="Shutting pve down cleanly now." ;;
    *) logger -t homelab-ups "unknown event '${1:-}'"; exit 0 ;;
esac
msg="$msg $(state)"

if [ -n "$DRY" ]; then
    printf '%s: %s\n' "$title" "$msg"
    if [ "$1" = onbatt-timeout ]; then echo "would run: upsmon -c fsd"; fi
    exit 0
fi

if [ "$1" = onbatt-timeout ]; then
    # Shut down first: the push may wait out its retries on a dark network,
    # and the shutdown must not wait with it.
    /usr/sbin/upsmon -c fsd 2>&1 | logger -t homelab-ups
fi

{
    timeout 240 python3 "$REPO/scripts/notify.py" --title "$title" --message "$msg"
    echo "$1: notify.py exited $?"
} 2>&1 | logger -t homelab-ups

exit 0
