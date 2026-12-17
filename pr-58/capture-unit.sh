#!/usr/bin/env bash
# usage: capture-unit.sh <install.sh> <label>; the real script in a systemd unit, as on the Deck
inst=$1 label=$2 t=/tmp/unit-$label
rm -rf "$t" && mkdir -p "$t" && : >"$t/uinput" && printf 'ID=steamos\n' >"$t/osr"
printf '%s\n' 'KERNEL=="uinput", SUBSYSTEM=="misc", TAG+="uaccess", OPTIONS+="static_node=uinput"' >"$t/99-gotg-uinput.rules"
# Stubbed: nix and the build (done before this step on the Deck), sudo (no password, no tty), Steam.
awk '/^main "\$@"$/{
  print "ensure_nix() { :; }; ensure_flakes() { :; }; install_gotg() { step \"building GOTG (stubbed: built and tested on the Deck)\"; }"
  print "add_to_steam() { step \"putting GOTG in your Steam library\"; }"
  print "sudo() { [[ $1 == -v ]] && echo \"sudo: a terminal is required to read the password\" >&2; return 1; }"
  print "passwd() { echo \"deck P 12/01/2026 0 99999 7 -1\"; }"
  print "have_terminal() { return 1; }"
} {print}' "$inst" >"$t/install.sh"
unit=gotg-install-$label-$(date +%s%N)
systemd-run --wait --collect -q -u "$unit" -E PATH="$PATH" -E USER=deck -E HOME="$t" -E GOTG_INHIBIT_BIN="$t/none" \
  -E GOTG_UINPUT="$t/uinput" -E GOTG_UHID="$t/no-uhid" -E GOTG_UDEV_PATH="$t/99-gotg-uinput.rules" \
  -E GOTG_UHID_UDEV_PATH="$t/99-gotg-uhid.rules" -E GOTG_OS_RELEASE="$t/osr" bash "$t/install.sh" >/dev/null 2>&1
echo '$ systemd-run --wait bash install.sh   # a set-up Deck: uinput rule in force, /dev/uhid root-only'
journalctl -q -o cat -u "$unit" --no-pager | grep -v "^Started \|^$unit\|Deactivated\|^\s*$" | grep -v "^  nix \|registry\|^  Restart\|once, at\|update wipes\|controller permission\|the home partition\|back\.\|^  GOTG" 
echo "$ systemctl show gotg-install-$label   # after --collect"; systemctl show "$unit" -p LoadState -p Result -p ExecMainStatus 2>/dev/null | tr '\n' ' '; echo; journalctl -q -o cat -u "$unit" --no-pager | grep -o "Main process exited.*\|Deactivated successfully.*\|Failed with result.*" | head -2 | sed "s|^|journal: |"
