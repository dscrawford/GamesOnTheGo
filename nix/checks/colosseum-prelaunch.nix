# Colosseum's first-run RVZ-to-ISO conversion, with a fake dolphin-tool: a
# failed one must exit, say so and keep nothing; a good one is stamped and not
# redone. Then the real port, given what the launch exports: every variable is
# one the binary reads, and it opens the disc COLO_DISC names.
{ pkgs, packages }:
let
  port = packages.colo-port;
  env = import ../../src/client/env/games/gamecube/usa.pokemon_colosseum.pc.nix {
    inherit pkgs;
    gotgPkgs.colo-port = port;
  };
  # Fails while $FAKE_FAIL is set; counts its runs in $FAKE_RUNS.
  fake = pkgs.writeShellScriptBin "dolphin-tool" ''
    echo run >>"$FAKE_RUNS"
    while [ $# -gt 0 ]; do [ "$1" = -o ] && out="$2"; shift; done
    echo partial >"$out"
    [ -z "''${FAKE_FAIL:-}" ] || { echo "not enough space" >&2; exit 1; }
    head -c 4096 /dev/zero >"$out"
  '';
  # What the launch exports, as the port would see it.
  launch = pkgs.writeText "colosseum-prelaunch.sh" (
    builtins.unsafeDiscardStringContext env.preLaunch
    + ''
      printf '%s|%s|%s\n' "$SMS_FULLSCREEN" "$COLO_DISC" "$PWD" >"$SEEN"
      env | grep -E '^(SMS|COLO)_' | cut -d= -f1 >"$SEEN.vars"
    ''
  );
in
pkgs.runCommand "check-colosseum-prelaunch" { nativeBuildInputs = [ pkgs.binutils ]; } ''
  set -u
  export state=$TMPDIR/state target=$TMPDIR/game.rvz FAKE_RUNS=$TMPDIR/runs SEEN=$TMPDIR/seen
  export PATH=${fake}/bin:$PATH
  echo rvz >"$target"
  run() { (cd "$TMPDIR" && gotg_fullscreen="''${FS:-}" ${pkgs.bash}/bin/bash -euo pipefail ${launch}) 2>"$TMPDIR/err"; }

  if FAKE_FAIL=1 run; then echo "a failed conversion launched the game"; exit 1; fi
  grep -q "could not convert" "$TMPDIR/err" || { cat "$TMPDIR/err"; echo "no reason given"; exit 1; }
  grep -q "not enough space" "$TMPDIR/err" || { echo "the converter's own reason was lost"; exit 1; }
  [ ! -e "$state/assets" ] || { echo "a failed conversion left assets/ behind"; exit 1; }

  run || { cat "$TMPDIR/err"; echo "a good conversion failed"; exit 1; }
  [ -s "$state/assets/.gotg-disc" ] && [ -f "$state/assets/.gotg-derived" ] || { echo "no stamp or marker"; exit 1; }
  [ "$(cat "$SEEN")" = "0|$state/assets/GC6E01.iso|$state/run" ] || { cat "$SEEN"; echo "windowed: wrong disc, mode or cwd"; exit 1; }
  FS=--fullscreen run
  [ "$(cut -d'|' -f1 "$SEEN")" = 1 ] || { echo "full screen was not asked for"; exit 1; }
  [ "$(wc -l <"$FAKE_RUNS")" -eq 2 ] || { echo "a stamped disc was converted again"; exit 1; }
  touch -d 2001-01-01 "$target"
  run
  [ "$(wc -l <"$FAKE_RUNS")" -eq 3 ] || { echo "a changed install was not converted again"; exit 1; }

  iso=$TMPDIR/game.iso
  echo iso >"$iso"
  target=$iso run
  [ "$(cut -d'|' -f2 "$SEEN")" = "$iso" ] || { echo "an ISO was not passed as it is"; exit 1; }

  unset state
  if (cd "$TMPDIR" && ${pkgs.bash}/bin/bash -eu ${launch}) 2>/dev/null; then echo "an empty state ran"; exit 1; fi

  # The real binary reads each variable the launch sets.
  strings ${port}/bin/colosseum >"$TMPDIR/strings"
  for v in $(cat "$SEEN.vars"); do
    grep -qx "$v" "$TMPDIR/strings" || { echo "the port never reads $v"; exit 1; }
  done
  # And opens the disc it is given: a blank one is refused by name.
  head -c 4096 /dev/zero >"$TMPDIR/blank.iso"
  if (cd "$TMPDIR" && COLO_DISC=$TMPDIR/blank.iso ${port}/bin/colosseum) >"$TMPDIR/out" 2>&1; then
    echo "a blank disc ran"; exit 1
  fi
  grep -q "disc image needed" "$TMPDIR/out" || { cat "$TMPDIR/out"; echo "the port did not get to its disc"; exit 1; }
  touch $out
''
