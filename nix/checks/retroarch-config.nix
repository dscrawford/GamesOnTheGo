# RetroArch runs on gotg.cfg from the first launch: the generated launcher,
# on a fresh state and again, with the real RetroArch kept off the display
# (null drivers appended after gotg.cfg, no content). What it ran with is
# read back from its log and from the config it saves on exit. 4403e4d's first launch on a Deck ran on RetroArch's
# defaults (udev, glcore, no seats) because RetroArch skips --appendconfig
# when its --config file does not exist yet.
{ pkgs, packages }:
let
  headless = pkgs.writeText "headless.cfg" ''
    video_driver = "null"
    audio_driver = "null"
    input_driver = "null"
  '';
  # The launcher's RetroArch, minus the window and the content.
  retroarch = pkgs.writeShellScript "retroarch-headless" ''
    args=()
    while [ $# -gt 0 ]; do
      case "$1" in
        --appendconfig) args+=("$1" "$2|${headless}"); shift 2 ;;
        --config | --log-file) args+=("$1" "$2"); shift 2 ;;
        --verbose) args+=("$1"); shift ;;
        *) shift ;;
      esac
    done
    HOME="$TMPDIR/home" timeout 30 ${pkgs.retroarch-bare}/bin/retroarch "''${args[@]}" --max-frames=1 || true
  '';
  launch =
    machine:
    pkgs.runCommand "retroarch-config-${machine}" { } ''
      mkdir -p "$TMPDIR/home"
      for n in 1 2; do
        GOTG_RETROARCH_BIN=${retroarch} GOTG_FULLSCREEN=0 GOTG_ENV_STATE="$TMPDIR/state" \
          GOTG_MACHINE=${machine} GOTG_EXTERNAL_DISPLAY=0 \
          ${packages.env-n64}/bin/gotg-play /nowhere/game.z64 >/dev/null 2>&1 || true
        mkdir -p $out
        cp "$TMPDIR/state/config/retroarch/retroarch.log" $out/launch-$n.log || : >$out/launch-$n.log
        cp "$TMPDIR/state/config/retroarch/retroarch.cfg" $out/saved-$n.cfg || : >$out/saved-$n.cfg
        cp "$TMPDIR/state/config/retroarch/gotg.cfg" $out/gotg.cfg
      done
    '';
in
pkgs.runCommand "check-retroarch-config" { } ''
  fail() { echo "FAIL: $*" >&2; exit 1; }
  for run in ${launch "desktop"} ${launch "deck"}; do
    want="$(sed -n 's/^input_joypad_driver = "\(.*\)"$/\1/p' $run/gotg.cfg)"
    [ "$want" = sdl2 ] || fail "$run/gotg.cfg names joypad driver '$want'"
    for n in 1 2; do
      log=$run/launch-$n.log saved=$run/saved-$n.cfg
      ! grep -q 'Config not found' $log || fail "launch $n: $(grep 'Config not found' $log)"
      grep -q "Found joypad driver: \"$want\"" $log \
        || fail "launch $n: not on $want: $(grep -i 'joypad driver' $log)"
      # Saved on exit: the settings it ran with.
      grep -qx "input_joypad_driver = \"$want\"" $saved || fail "launch $n saved $(grep '^input_joypad_driver' $saved)"
      grep -q '^joypad_autoconfig_dir = ".*/config/retroarch/autoconfig"$' $saved \
        || fail "launch $n saved $(grep '^joypad_autoconfig_dir' $saved)"
    done
  done
  touch $out
''
