# GBA games read only the D-pad: the real launcher's mGBA remap has the left
# stick press it (analog_dpad_mode 1) for players 1-4, ares' A and B kept.
{ pkgs, packages }:
let
  # RetroArch reads the remap once the core has loaded the content; here the
  # file the launcher left for it is what is checked.
  retroarch = pkgs.writeShellScript "retroarch-remap" ''
    cp "$GOTG_RETROARCH_STATE/config/retroarch/remaps/mGBA/mGBA.rmp" "$OUT_RMP"
  '';
in
pkgs.runCommand "check-gba-stick-dpad" { } ''
  fail() { echo "FAIL: $*" >&2; exit 1; }
  export HOME=$TMPDIR OUT_RMP=$TMPDIR/mGBA.rmp
  GOTG_RETROARCH_BIN=${retroarch} GOTG_FULLSCREEN=0 GOTG_ENV_STATE="$TMPDIR/state" \
    ${packages.env-gba}/bin/gotg-play /nowhere/game.gba >launch.log 2>&1 \
    || { cat launch.log; fail "the launch"; }
  [ -s "$OUT_RMP" ] || { cat launch.log; fail "no mGBA remap was written"; }
  for n in 1 2 3 4; do
    grep -qx "input_player''${n}_analog_dpad_mode = \"1\"" "$OUT_RMP" \
      || { cat "$OUT_RMP"; fail "player $n: the left stick does not press the D-pad"; }
    grep -qx "input_player''${n}_btn_a = \"0\"" "$OUT_RMP" \
      || { cat "$OUT_RMP"; fail "player $n: lost ares' A"; }
  done
  touch $out
''
