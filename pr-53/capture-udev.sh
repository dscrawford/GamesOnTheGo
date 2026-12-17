#!/usr/bin/env bash
# usage: capture-udev.sh <install.sh> ; dry run of ensure_uinput on a machine where uinput is writable and uhid is not
inst=$1 t=$(mktemp -d)
: >"$t/uinput"
echo '$ bash install.sh --dry-run   # /dev/uinput writable (old rule), /dev/uhid not'
GOTG_INSTALL_LIB=1 GOTG_UINPUT="$t/uinput" GOTG_UHID="$t/no-uhid" GOTG_UDEV_PATH=/etc/udev/rules.d/99-gotg-uinput.rules \
  bash -c ". '$inst'; C_DIM=''; C_OFF=''; C_OK=''; need_sudo() { :; }; readonly_root() { return 1; }; DRY_RUN=1 ensure_uinput" 2>&1
rm -rf "$t"
