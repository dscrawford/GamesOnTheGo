# DKR-R's pad bindings, seeded once by its preLaunch, kept when the player changes them.
{ pkgs }:
let
  game = import ../../src/client/env/games/n64/usa.diddy_kong_racing_rev1.nix {
    inherit pkgs;
    helpers = { };
    gotgPkgs.dkr-r = "/nonexistent/dkr-r";
  };
  launch = pkgs.writeText "dkr-r-prelaunch.sh" game.preLaunch;
  # What DKR-R 1.0.25 writes on its own, cut to what the seed reads.
  stock = pkgs.writeText "dkr-port-settings.ini" ''
    settings_version=9
    window_mode=1
    quick_restart_enabled=0
    quick_restart_controller_primary=12
    quick_restart_controller_secondary=6
    shortcut.quick_restart.controller_primary=12
    shortcut.quick_restart.controller_secondary=6
    shortcut.toggle_overlay.controller_primary=4
    shortcut.toggle_overlay.controller_secondary=-1
    shortcut.recenter_gyro.controller_primary=7
    shortcut.recenter_gyro.controller_secondary=8
    sdk2_tools_chord=1
    player1.controller_binding.a=0
    player1.controller_binding.b=2
    player1.controller_binding_secondary.b=-1
    player1.controller_binding.start=6
    player2.controller_binding.b=2
    player2.controller_binding_secondary.b=-1
    settings_complete=1
  '';
in
pkgs.runCommand "check-dkr-r-controls" { nativeBuildInputs = [ pkgs.jq ]; } ''
  set -u
  fail() { echo "FAIL: $*" >&2; cat "$ini" >&2; exit 1; }
  export state=$TMPDIR/state target=$TMPDIR/dkr.z64
  echo rom >"$target"
  ini=$state/dkr-r/dkr-port-settings.ini
  run() { ${pkgs.bash}/bin/bash -euo pipefail ${launch} || fail "the preLaunch failed"; }
  has() { grep -qx "$1" "$ini" || fail "no $1"; }
  is() { [ "$(grep -c "^''${1%%=*}=" "$ini")" -eq 1 ] && has "$1"; }

  # The owner's desktop: the port's defaults, then GOTG's.
  mkdir -p "$state/dkr-r" && cp ${stock} "$ini" && chmod u+w "$ini"
  run
  for p in 1 2 3 4; do
    is "player$p.controller_binding.b=1"
    is "player$p.controller_binding_secondary.b=2"
  done
  is shortcut.toggle_overlay.controller_primary=4
  is shortcut.toggle_overlay.controller_secondary=6
  for k in shortcut.quick_restart.controller quick_restart_controller shortcut.recenter_gyro.controller; do
    is "''${k}_primary=-1"
    is "''${k}_secondary=-1"
  done
  is sdk2_tools_chord=0
  is player1.controller_binding.start=6
  is window_mode=0
  [ "$(tail -n 1 "$ini")" = settings_complete=1 ] || fail "settings_complete is not last"
  [ "$(cat "$state/dkr-r/.gotg-controls")" = 1 ] || fail "no stamp"

  # Changed in the port's menu after: kept.
  sed -i 's/^player1.controller_binding.b=1/player1.controller_binding.b=3/; s/^sdk2_tools_chord=0/sdk2_tools_chord=1/' "$ini"
  run
  is player1.controller_binding.b=3
  is sdk2_tools_chord=1

  # Changed before GOTG ever seeded (no stamp): kept, shortcut pairs whole.
  rm "$state/dkr-r/.gotg-controls"
  cp ${stock} "$ini" && chmod u+w "$ini"
  sed -i 's/^player2.controller_binding.b=2/player2.controller_binding.b=3/; s/^shortcut.toggle_overlay.controller_primary=4/shortcut.toggle_overlay.controller_primary=5/' "$ini"
  run
  is player2.controller_binding.b=3
  is player2.controller_binding_secondary.b=-1
  is shortcut.toggle_overlay.controller_primary=5
  is shortcut.toggle_overlay.controller_secondary=-1
  is player1.controller_binding.b=1

  # The overlay's reset: every pad binding goes to the port's, then GOTG's.
  GOTG_CONTROL_DEFAULTS=1 run
  is player2.controller_binding.b=1
  is shortcut.toggle_overlay.controller_primary=4
  is shortcut.toggle_overlay.controller_secondary=6
  ! grep -q '^player1.controller_binding.start=' "$ini" || fail "the reset kept a pad binding"
  is window_mode=0

  # A first launch: no ini at all.
  rm -rf "$state/dkr-r"
  run
  is player1.controller_binding.b=1
  is shortcut.toggle_overlay.controller_secondary=6
  touch $out
''
