#!/usr/bin/env bash
# Print the current connector name (e.g. DP-5) of the connected monitor whose
# EDID contains NAME (its model name or serial, e.g. PG32UCDP).
#
# Connector names on relentless change between boots: the NVIDIA and AMD
# drivers race, and whichever loads first takes DP-1/HDMI-A-1. Anything that
# needs a connector name (xrandr, Sunshine output_name, awww) asks this script
# instead of hard-coding one. Reads sysfs, so it works without Hyprland.
#
# Exit 0 and print one name; exit 1 when no monitor or several monitors match;
# exit 2 when NAME is missing.
set -uo pipefail

name="${1:-}"
if [ -z "$name" ]; then
    echo "usage: ${0##*/} EDID-NAME   (e.g. PG32UCDP)" >&2
    exit 2
fi

matches=()
for c in /sys/class/drm/card*-*; do
    [ "$(cat "$c/status" 2>/dev/null)" = connected ] || continue
    if strings -n 4 "$c/edid" 2>/dev/null | grep -qxF -- "$name"; then
        b="${c##*/}"
        matches+=("${b#card*-}")
    fi
done

case "${#matches[@]}" in
    1) echo "${matches[0]}" ;;
    0) echo "${0##*/}: no connected monitor has \"$name\" in its EDID" >&2; exit 1 ;;
    *) echo "${0##*/}: several monitors match \"$name\": ${matches[*]}" >&2; exit 1 ;;
esac
