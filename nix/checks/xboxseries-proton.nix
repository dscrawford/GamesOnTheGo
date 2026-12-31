# Xbox Series: Darner and larp run on the pinned GE even beside Steam's Proton
# Experimental, which GOTG_PROTON=experimental picks from any Steam library.
{ pkgs }:
let
  darner = import ../../src/client/env/games/xboxseries/world.grand_theft_auto_vi.darner.nix {
    base.env.PROTONPATH = "/nonexistent/ge";
    gotgPkgs = { };
    helpers = { };
  };
  larp = import ../../src/client/env/xboxseries.nix {
    inherit pkgs;
    gotgPkgs = { };
    helpers = { };
  };
  darnerLaunch = pkgs.writeText "darner-prelaunch.sh" darner.preLaunch;
  larpLaunch = pkgs.writeText "larp-prelaunch.sh" larp.preLaunch;
in
pkgs.runCommand "check-xboxseries-proton" { } ''
  set -u
  export PATH=${pkgs.coreutils}/bin:${pkgs.gnugrep}/bin
  fail() { echo "FAIL: $*" >&2; exit 1; }
  export DARNER_DATA_DIR=$TMPDIR/darner/data saves_state=$TMPDIR/saves
  export GOTG_NVIDIA_SMI=/nonexistent/nvidia-smi GOTG_DRM_DIR=$TMPDIR/no-drm
  # larp's prefix and DLL already in place, so its preLaunch only picks.
  export LARP_HOME=$TMPDIR/larp
  mkdir -p $LARP_HOME/pfx/pfx/drive_c/windows/system32
  touch $LARP_HOME/pfx/pfx/system.reg
  truncate -s 2000000 $LARP_HOME/pfx/pfx/drive_c/windows/system32/d3dcompiler_47.dll

  # A Steam whose second library, named in libraryfolders.vdf, has Experimental.
  export HOME=$TMPDIR/home
  steam=$HOME/.local/share/Steam
  games="$TMPDIR/Steam Games"
  exp="$games/steamapps/common/Proton - Experimental"
  mkdir -p $steam/steamapps "$exp"
  printf '#!/bin/sh\n' >"$exp/proton"
  echo "1766400000 experimental-11.0-20261214" >"$exp/version"
  cat >$steam/steamapps/libraryfolders.vdf <<EOF
  "libraryfolders"
  {
  	"0"
  	{
  		"path"		"$steam"
  		"apps"		{ "228980"		"0" }
  	}
  	"1"
  	{
  		"path"		"$games"
  		"apps"		{ "1493710"		"0" }
  	}
  }
  EOF

  # The PROTONPATH a launch hands umu, and its log, from a preLaunch.
  pick() { # launch
    PROTONPATH=/nonexistent/ge ${pkgs.bash}/bin/bash -euo pipefail -c \
      '. "$1" 2>"$TMPDIR/log"; printf "%s" "$PROTONPATH"' _ "$1"
  }
  expect() { # launch want what
    got=$(pick "$1") || fail "$3: the preLaunch failed: $(cat $TMPDIR/log)"
    [ "$got" = "$2" ] || fail "$3: wanted $2, got $got"
  }

  unset GOTG_PROTON
  expect ${darnerLaunch} /nonexistent/ge "darner keeps GE beside Experimental"
  grep -q "gotg: Proton: GE-Proton (pinned), /nonexistent/ge" $TMPDIR/log || fail "darner's log: $(cat $TMPDIR/log)"
  expect ${larpLaunch} /nonexistent/ge "larp keeps GE beside Experimental"
  grep -q "gotg: Proton: GE-Proton (pinned), /nonexistent/ge" $TMPDIR/log || fail "larp's log: $(cat $TMPDIR/log)"
  GOTG_PROTON=experimental expect ${darnerLaunch} "$exp" "darner, GOTG_PROTON=experimental, a second library"
  grep -q "gotg: Proton: Proton Experimental, $exp (version 1766400000 experimental-11.0-20261214)" $TMPDIR/log \
    || fail "darner's Experimental log: $(cat $TMPDIR/log)"

  # The override wins, either way.
  GOTG_PROTON=ge expect ${darnerLaunch} /nonexistent/ge "darner, GOTG_PROTON=ge"
  GOTG_PROTON=experimental expect ${larpLaunch} "$exp" "larp, GOTG_PROTON=experimental"
  own=$TMPDIR/own-proton
  mkdir -p $own && touch $own/proton
  GOTG_PROTON=$own expect ${darnerLaunch} $own "darner, GOTG_PROTON=<path>"
  GOTG_PROTON=UMU-Proton expect ${darnerLaunch} UMU-Proton "darner, GOTG_PROTON=UMU-Proton"
  if GOTG_PROTON=$TMPDIR/nothing pick ${darnerLaunch} >/dev/null; then
    fail "a GOTG_PROTON path with no proton script started"
  fi
  grep -q "has no proton script" $TMPDIR/log || fail "bad path's log: $(cat $TMPDIR/log)"

  # Experimental in Steam's own library, no libraryfolders.vdf.
  rm $steam/steamapps/libraryfolders.vdf
  mkdir -p "$steam/steamapps/common/Proton - Experimental"
  touch "$steam/steamapps/common/Proton - Experimental/proton"
  GOTG_PROTON=experimental expect ${darnerLaunch} "$steam/steamapps/common/Proton - Experimental" "darner, Experimental in Steam's root"

  # No Steam at all: GE, and the log says why.
  rm -rf $HOME/.local/share/Steam
  GOTG_PROTON=experimental expect ${darnerLaunch} /nonexistent/ge "darner, GOTG_PROTON=experimental, no Steam"
  grep -q "no Proton Experimental in Steam's libraries" $TMPDIR/log || fail "fallback log: $(cat $TMPDIR/log)"
  GOTG_PROTON=experimental expect ${larpLaunch} /nonexistent/ge "larp, GOTG_PROTON=experimental, no Steam"
  touch $out
''
