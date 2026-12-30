# The N64 ports seed RB as R, both triggers as Z and libultraship's rumble once,
# and again on the overlay's reset: libultraship (lusPads), RecompFrontend
# (recompControls), sm64coopdx.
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
    # Every id a port names is a mapping the file holds.
    for id in $(jq -r ".CVars.$c.Port$n | [.Buttons[], .LeftStick[]] | join(\"\") | split(\",\")[] | select(. != \"\")" fresh.json); do
      jq -e --arg id "$id" ".CVars.$c | (.ButtonMappings[\$id] // .AxisDirectionMappings[\$id])" fresh.json >/dev/null
    done
  done
  [ "$(jq -r ".CVars.$c.ButtonMappings[\"P0-B8192-SDLA5-ADP\"] | [.ButtonMappingClass, .Bitmask, .SDLControllerAxis, .AxisDirection] | join(\" \")" fresh.json)" \
    = "SDLAxisDirectionToButtonMapping 8192 5 1" ]
  # Every seated port rumbles, as a port's own first run would have it.
  for p in 0 1 2 3; do
    n=$((p + 1))
    [ "$(jq -r ".CVars.$c.Port$n.RumbleMappingIds" fresh.json)" = "P$p," ]
    [ "$(jq -r ".CVars.$c.RumbleMappings.P$p | [.RumbleMappingClass, .LowFrequencyIntensity, .HighFrequencyIntensity] | join(\" \")" fresh.json)" \
      = "SDLRumbleMapping 50 50" ]
  done

  # A port with a mapping of its own keeps it; one without is seeded beside it.
  echo '{"CVars":{"gControllers":{"Port1":{"HasConfig":1,"Buttons":{"RButtonMappingIds":"P0-B16-SDLA5-ADP,"}}}}}' >kept.json
  # A port seeded before rumble was is given it once; its buttons stay.
  kept='{"HasConfig":1,"Buttons":{"RButtonMappingIds":"P0-B16-SDLA5-ADP,"},"RumbleMappingIds":"P0,","GotgRumble":1}'
  ${lus} kept.json
  [ "$(jq -c ".CVars.$c.Port1" kept.json)" = "$kept" ]
  [ "$(jq -r ".CVars.$c.Port2.Buttons.RButtonMappingIds" kept.json)" = "P1-B16-SDLB10," ]
  # Rumble removed in the port's menu is not given back.
  jq "del(.CVars.$c.Port1.RumbleMappingIds, .CVars.$c.RumbleMappings.P0)" kept.json >off.json
  ${lus} off.json
  [ "$(jq -c "[.CVars.$c.Port1.RumbleMappingIds, .CVars.$c.RumbleMappings.P0]" off.json)" = "[null,null]" ]
  # Rumble the port configured itself keeps its strength.
  echo '{"CVars":{"gControllers":{"Port1":{"HasConfig":1,"RumbleMappingIds":"P0,"},"RumbleMappings":{"P0":{"RumbleMappingClass":"SDLRumbleMapping","LowFrequencyIntensity":80,"HighFrequencyIntensity":20}}}}}' >own.json
  ${lus} own.json
  [ "$(jq -c ".CVars.$c.RumbleMappings.P0 | [.LowFrequencyIntensity, .HighFrequencyIntensity]" own.json)" = "[80,20]" ]
  # Set but empty is not an ask.
  GOTG_CONTROL_DEFAULTS= ${lus} kept.json
  [ "$(jq -c ".CVars.$c.Port1" kept.json)" = "$kept" ]
  # The overlay's reset: every controller cvar goes, and GOTG's come back.
  GOTG_CONTROL_DEFAULTS=1 ${lus} kept.json
  [ "$(jq -r ".CVars.$c.Port1.Buttons.RButtonMappingIds" kept.json)" = "P0-B16-SDLB10," ]
  [ "$(jq -r ".CVars.$c.ButtonMappings[\"P0-B16-SDLA5-ADP\"]" kept.json)" = null ]
  [ "$(jq -r ".CVars.$c.Port1.RumbleMappingIds" kept.json)" = "P0," ]

  state=$PWD/recomp
  export state
  ${recompSeed}
  f=recomp/.config/Port/controls.json
  sp='.profiles[] | select(.key == "controller_sp") | .mappings'
  [ "$(jq -c "$sp.R" $f)" = '[{"input_id":10,"input_type":3},{"input_id":0,"input_type":0}]' ]
  [ "$(jq -c "$sp.Z" $f)" = '[{"input_id":5,"input_type":4},{"input_id":6,"input_type":4}]' ]
  [ "$(jq -c "$sp.L" $f)" = '[{"input_id":9,"input_type":3},{"input_id":0,"input_type":0}]' ]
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
