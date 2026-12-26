#!/usr/bin/env bash
# sim.sh <rev>: the guest part of an mp-3p launch at <rev>, as a player starts it (GOTG_ACMP_AUTOJOIN unset).
set -u
root=$(mktemp -d); saves=$root/mp; state=$root/mp-3p; mkdir -p "$saves/acgc-mp/save"
gotg_acmp_home() { mkdir -p "$1/save"; touch "$1/settings.ini"; }
gotg_town=$saves/x; gotg_port=7777; gotg_saves=$saves; players=3; unset GOTG_ACMP_AUTOJOIN
HOOK='[ "$gotg_n" -gt 1 ] && { p=$(printf "%s\n" "${gotg_argv[@]}" | grep -A1 -- --guest-profile | tail -1); f="$gotg_home/save/mp/guest_p$gotg_n.ini"; printf "player %s  --guest-profile %-4s  profile name: %s\n" "$gotg_n" "${p:--}" "$( [ -f "$f" ] && sed -n "s/^name = //p" "$f" || echo "(none: the port default, same for every guest)")"; }'
export HOOK
eval "$(bash /workspace/viz/343/extract.sh "$1")"
