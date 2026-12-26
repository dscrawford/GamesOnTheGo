# The N64 ports seed RB as R, both triggers as Z and B on the pad's B and X
# once, and again on the overlay's reset: libultraship (lusPads),
# RecompFrontend (recompControls), sm64coopdx (R and Z only: its X is its own).
{ pkgs }:
let
  inherit (pkgs) lib;
  harkinian = import ../../src/client/env/emulators/harkinian.nix {
    inherit pkgs lib;
    steps = { };
  };
  recomp = import ../../src/client/env/emulators/recomp-port.nix {
    inherit pkgs;
    steps = { };
  };
  lus = pkgs.writeShellScript "lus-seed" (
    harkinian.lusSettings {
      file = ''"$1"'';
      unsaid = { };
      pads.ports = 4;
    }
  );
  recompSeed = pkgs.writeShellScript "recomp-seed" (recomp.recompControls "Port");
  sm64Binds = "${import ../../src/client/env/emulators/sm64-binds.nix { inherit pkgs; }}/bin/gotg-sm64-binds";
in
pkgs.runCommand "check-n64-port-pads" { nativeBuildInputs = [ pkgs.jq ]; } ''
  set -euo pipefail
  c=gControllers
  ${lus} fresh.json
  for p in 0 1 2 3; do
    n=$((p + 1))
    [ "$(jq -r ".CVars.$c.Port$n.Buttons.RButtonMappingIds" fresh.json)" = "P$p-B16-SDLB10," ]
    [ "$(jq -r ".CVars.$c.Port$n.Buttons.LButtonMappingIds" fresh.json)" = "P$p-B32-SDLB9," ]
    [ "$(jq -r ".CVars.$c.Port$n.Buttons.ZButtonMappingIds" fresh.json)" = "P$p-B8192-SDLA4-ADP,P$p-B8192-SDLA5-ADP," ]
    [ "$(jq -r ".CVars.$c.Port$n.Buttons.BButtonMappingIds" fresh.json)" = "P$p-B16384-SDLB1,P$p-B16384-SDLB2," ]
    # Every id a port names is a mapping the file holds.
    for id in $(jq -r ".CVars.$c.Port$n | [.Buttons[], .LeftStick[]] | join(\"\") | split(\",\")[] | select(. != \"\")" fresh.json); do
      jq -e --arg id "$id" ".CVars.$c | (.ButtonMappings[\$id] // .AxisDirectionMappings[\$id])" fresh.json >/dev/null
    done
  done
  [ "$(jq -r ".CVars.$c.ButtonMappings[\"P0-B8192-SDLA5-ADP\"] | [.ButtonMappingClass, .Bitmask, .SDLControllerAxis, .AxisDirection] | join(\" \")" fresh.json)" \
    = "SDLAxisDirectionToButtonMapping 8192 5 1" ]

  # A port with a mapping of its own keeps it; one without is seeded beside it.
  echo '{"CVars":{"gControllers":{"Port1":{"HasConfig":1,"Buttons":{"RButtonMappingIds":"P0-B16-SDLA5-ADP,"}}}}}' >kept.json
  ${lus} kept.json
  [ "$(jq -c ".CVars.$c.Port1" kept.json)" = '{"HasConfig":1,"Buttons":{"RButtonMappingIds":"P0-B16-SDLA5-ADP,"}}' ]
  [ "$(jq -r ".CVars.$c.Port2.Buttons.RButtonMappingIds" kept.json)" = "P1-B16-SDLB10," ]
  # Set but empty is not an ask.
  GOTG_CONTROL_DEFAULTS= ${lus} kept.json
  [ "$(jq -c ".CVars.$c.Port1" kept.json)" = '{"HasConfig":1,"Buttons":{"RButtonMappingIds":"P0-B16-SDLA5-ADP,"}}' ]
  # The overlay's reset: every controller cvar goes, and GOTG's come back.
  GOTG_CONTROL_DEFAULTS=1 ${lus} kept.json
  [ "$(jq -r ".CVars.$c.Port1.Buttons.RButtonMappingIds" kept.json)" = "P0-B16-SDLB10," ]
  [ "$(jq -r ".CVars.$c.ButtonMappings[\"P0-B16-SDLA5-ADP\"]" kept.json)" = null ]

  state=$PWD/recomp
  export state
  ${recompSeed}
  f=recomp/.config/Port/controls.json
  sp='.profiles[] | select(.key == "controller_sp") | .mappings'
  [ "$(jq -c "$sp.R" $f)" = '[{"input_id":10,"input_type":3},{"input_id":0,"input_type":0}]' ]
  [ "$(jq -c "$sp.Z" $f)" = '[{"input_id":5,"input_type":4},{"input_id":6,"input_type":4}]' ]
  [ "$(jq -c "$sp.L" $f)" = '[{"input_id":9,"input_type":3},{"input_id":0,"input_type":0}]' ]
  # B on the pad's B and X, and C-left and C-right on the right stick alone.
  [ "$(jq -c "$sp.B" $f)" = '[{"input_id":1,"input_type":3},{"input_id":2,"input_type":3}]' ]
  [ "$(jq -c "$sp.C_LEFT" $f)" = '[{"input_id":-3,"input_type":4},{"input_id":0,"input_type":0}]' ]
  [ "$(jq -c "$sp.C_RIGHT" $f)" = '[{"input_id":3,"input_type":4},{"input_id":0,"input_type":0}]' ]
  echo '{"version":3}' >$f
  ${recompSeed}
  [ "$(cat $f)" = '{"version":3}' ]
  GOTG_CONTROL_DEFAULTS=1 ${recompSeed}
  [ "$(jq -c "$sp.R" $f)" = '[{"input_id":10,"input_type":3},{"input_id":0,"input_type":0}]' ]

  printf 'key_a 0026 1000 1103\n' >sm64.txt
  ${sm64Binds} sm64.txt
  grep -qx 'key_r 0036 100a ffff' sm64.txt
  grep -qx 'key_z 0025 101a 101b' sm64.txt
  printf 'key_r 0036 1009 ffff\n' >mine.txt
  ${sm64Binds} mine.txt
  grep -qx 'key_r 0036 1009 ffff' mine.txt
  [ "$(grep -c '^key_r ' mine.txt)" -eq 1 ]
  printf 'key_a 0026 1001 1103\nkey_r 0036 1009 ffff\nwindow_full true\n' >mine.txt
  GOTG_CONTROL_DEFAULTS=1 ${sm64Binds} mine.txt
  [ "$(cat mine.txt)" = "$(printf 'window_full true\nkey_r 0036 100a ffff\nkey_z 0025 101a 101b')" ]
  touch $out
''
