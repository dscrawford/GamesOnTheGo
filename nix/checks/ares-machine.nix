# The ares N64 machine profile (alternatives/n64/ares.nix) reaches ares as
# `--setting` arguments, after the pins it overrides, and only on the machines
# it names. Run like ares-system.nix: the generated launcher with ares swapped
# for an argv printer (GOTG_ARES_BIN), once per machine. The Mario Party
# combos on ares (the game the profile was measured on) build their own
# command line from the platform's, so theirs is checked for the placeholder
# surviving.
{ pkgs, packages }:
let
  argvPrinter = pkgs.writeShellScript "print-argv" ''
    for a in "$@"; do printf '%s\n' "$a"; done
  '';
  argvOf =
    label: machine: external:
    pkgs.runCommand "ares-machine-argv-${label}" { } ''
      HOME=$TMPDIR GOTG_ARES_BIN=${argvPrinter} GOTG_FULLSCREEN=0 GOTG_ENV_STATE="$TMPDIR/state" \
        GOTG_MACHINE=${machine} GOTG_EXTERNAL_DISPLAY=${external} \
        ${packages.env-n64-ares}/bin/gotg-play /nowhere/game.z64 >$out
    '';
  desktop = argvOf "desktop" "desktop" "1";
  handheld = argvOf "deck" "deck" "0";
  docked = argvOf "deck-external" "deck" "1";
  unknown = argvOf "unknown" "toaster" "0";
in
pkgs.runCommand "check-ares-machine" { } ''
  fail() { echo "FAIL: $*" >&2; exit 1; }
  # Every --setting value, in order: what ares ends up with is the last one.
  settings() { grep -A1 -x -- --setting "$1" | grep -v -x -e --setting -e --; }
  last() { settings "$1" | grep "^$2=" | tail -1; }

  ! settings ${desktop} | grep -q '^Video/' \
    || fail "a desktop got the Deck's profile: $(settings ${desktop})"
  [ "$(tail -1 ${desktop})" = /nowhere/game.z64 ] || fail "desktop: the ROM is not last"
  [ "$(last ${desktop} Audio/Latency)" = Audio/Latency=60 ] || fail "desktop latency pin"

  for run in ${handheld} ${docked}; do
    [ "$(last $run Video/Quality)" = Video/Quality=HD ] || fail "$run: $(settings $run)"
    [ "$(last $run Video/DisableVideoInterfaceProcessing)" = Video/DisableVideoInterfaceProcessing=true ] \
      || fail "$run: VI filter on: $(settings $run)"
    [ "$(tail -1 $run)" = /nowhere/game.z64 ] || fail "$run: the ROM is not last"
  done
  # The overlay's F5 and F7 arrive while its menu has the focus.
  for run in ${desktop} ${handheld} ${docked} ${unknown}; do
    [ "$(last $run Input/Defocus)" = Input/Defocus=Allow ] || fail "$run: hotkeys dropped unfocused: $(settings $run)"
  done
  for run in ${unknown}; do
    ! settings $run | grep -q '^Video/' || fail "an unknown machine got a profile: $(settings $run)"
  done

  for env in ${packages.env-n64-usa_mario_party_3-combo-ares} ${packages.env-n64-usa_mario_party_3-combo-mp2-ares}; do
    gp=$(readlink -f $env/bin/gotg-play)
    grep -q "deck:\*) gotg_machine_args=(.*'Video/Quality=HD'" "$gp" \
      || fail "$env: no Deck profile"
    grep -qF ' ''${gotg_machine_args[@]+"''${gotg_machine_args[@]}"} ' "$gp" \
      || fail "$env: {machine} is not on the command line"
    grep -qF 'Input/Defocus=Allow' "$gp" || fail "$env: hotkeys dropped unfocused"
  done
  touch $out
''
