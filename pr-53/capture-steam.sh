#!/usr/bin/env bash
# usage: capture-steam.sh <install.sh> ; dry run of add_to_steam with Steam open and no terminal (setsid)
inst=$1 t=$(mktemp -d)
mkdir -p "$t/state/app/bin" && printf '#!/bin/sh\n' >"$t/state/app/bin/gotg" && chmod +x "$t/state/app/bin/gotg"
echo '$ setsid bash install.sh --dry-run   # Steam open, no terminal'
setsid bash -c "GOTG_INSTALL_LIB=1 GOTG_STATE_DIR='$t/state' . '$inst'; pgrep() { return 0; }; C_DIM=''; C_OFF=''; C_OK=''; DRY_RUN=1 add_to_steam" </dev/null 2>&1 | sed "s|$t/state|~/.local/state/gotg|g"
rm -rf "$t"
