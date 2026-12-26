#!/usr/bin/env bash
# extract.sh <rev>: the guest-home part of acgc-mp-split.nix at <rev>, as plain bash.
git -C /workspace/GamesOnTheGo show "$1:src/client/env/mods/acgc-mp-split.nix" |
  sed -n '/for gotg_n in \$(seq/,/# One argument per line/p' | sed '$d' |
  sed -e "s/''\\\${/\${/g" -e 's/\${toString players}/$players/' -e 's/\${loopback}/\/L/g' -e 's/\${lib.escapeShellArg run}/run/'
echo "${HOOK:-}"; echo done
