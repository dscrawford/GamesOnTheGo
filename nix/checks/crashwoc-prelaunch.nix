# NuWorld's first-run import. With a fake chdman and NuWorld: a failed import
# (a full disk, the wrong disc) must exit, say so and leave nothing behind.
# With the real environment, on blank DVD and CD CHDs: each goes through the
# right chdman extraction to NuWorld's own disc check, and the game gets exactly
# the env's arguments windowed and full screen (the first real run, a CD,
# failed after extractdvd). Every preview picture the binary's own table names
# is in place with its sha256 before it starts, so it never downloads one.
{ pkgs, packages }:
let
  helpers = import ../../src/client/env/machinery/helpers.nix {
    inherit pkgs;
    inherit (pkgs) lib;
  };
  # chdman fails while $FAKE_FAIL is set and counts its extractions in $FAKE_RUNS.
  chdman = pkgs.writeShellScript "chdman" ''
    if [ "$1" = info ]; then echo "Metadata:     Tag='CHT2'  Index=0  Length=86 bytes"; exit 0; fi
    echo run >>"$FAKE_RUNS"
    while [ $# -gt 0 ]; do [ "$1" = -o ] && out="$2"; shift; done
    if [ -n "''${FAKE_FAIL:-}" ]; then
      echo "Error writing file (out of space)" >&2
      exit 1
    fi
    echo iso >"$out"
  '';
  # Refuses $FAKE_WRONG's disc the way NuWorld does, after a partial copy.
  fake = pkgs.writeShellScriptBin "NuWorld" ''
    while [ $# -gt 0 ]; do [ "$1" = --data-dir ] && root="$2"; shift; done
    mkdir -p "$root/disc.partial"
    if [ -n "''${FAKE_WRONG:-}" ]; then
      echo "CrashWOC: NuWorld: import failed: not a disc NuWorld knows" >&2
      exit 1
    fi
    mv "$root/disc.partial" "$root/disc"
    echo "nuworld-disc 1" >"$root/disc/.nuworld-disc"
  '';
  env = helpers.crashwocPort {
    emulator = fake;
    chdman = "${chdman}";
    previews = "${game}/share/crashwoc/previews";
  };
  launch = pkgs.writeText "crashwoc-prelaunch.sh" env.preLaunch;

  real = packages.env-ps2-usa_crash_bandicoot_the_wrath_of_cortex_v1_01-pc;
  game = packages.crashwoc;
  # The pictures the launched binary would fetch: `name size sha256` a line.
  table = pkgs.runCommand "crashwoc-preview-table" {
    nativeBuildInputs = [ (pkgs.python3.withPackages (ps: [ ps.pyelftools ])) ];
  } "python3 -I ${../../pkgs/crashwoc/preview-table.py} ${game}/bin/NuWorld >$out";
  # What the env asks NuWorld for, from its own attrset, one argument a line.
  expected = pkgs.writeText "crashwoc-args" (
    pkgs.lib.concatMapStrings (a: builtins.replaceStrings [ "{state}" ] [ "@STATE@" ] a + "\n")
      (helpers.crashwocPort { emulator = game; }).args
  );
  # No game on any: a DVD, a CD as createcd makes one from an .iso
  # (MODE1/2048) and one as PS2 CDs are dumped, this disc included (MODE2/2352).
  discs = pkgs.runCommand "crashwoc-discs" { nativeBuildInputs = [ pkgs.mame-tools ]; } ''
    mkdir -p $out
    head -c 4194304 /dev/zero >blank.iso
    chdman createdvd -i blank.iso -o $out/blank-dvd.chd
    chdman createcd -i blank.iso -o $out/blank-cd-mode1.chd
    head -c $((2048 * 2352)) /dev/zero >raw.bin
    printf 'FILE "raw.bin" BINARY\n  TRACK 01 MODE2/2352\n    INDEX 01 00:00:00\n' >raw.cue
    chdman createcd -i raw.cue -o $out/blank-cd-mode2.chd
  '';
in
pkgs.runCommand "check-crashwoc-prelaunch" { nativeBuildInputs = [ pkgs.strace ]; } ''
  set -u
  export state=$TMPDIR/state target=$TMPDIR/game.chd FAKE_RUNS=$TMPDIR/runs
  run() { (cd "$TMPDIR" && ${pkgs.bash}/bin/bash -euo pipefail ${launch}) 2>"$TMPDIR/err"; }
  toml=$state/user/settings.toml

  if FAKE_FAIL=1 run; then echo "a failed unpack launched the game"; exit 1; fi
  grep -q "could not import Crash" "$TMPDIR/err" || { cat "$TMPDIR/err"; echo "no reason given"; exit 1; }
  grep -q "out of space" "$TMPDIR/err" || { echo "chdman's own reason was lost"; exit 1; }
  [ ! -e "$state/assets" ] || { echo "a failed unpack left assets/ behind"; exit 1; }

  if FAKE_WRONG=1 run; then echo "a disc NuWorld refused launched"; exit 1; fi
  grep -q "not a disc NuWorld knows" "$TMPDIR/err" || { echo "NuWorld's own reason was lost"; exit 1; }
  [ ! -e "$state/assets" ] || { echo "the wrong disc left assets/ behind"; exit 1; }

  mkdir -p "$state/user/saves" && echo save >"$state/user/saves/slot01.sav"
  run || { cat "$TMPDIR/err"; echo "a good import failed"; exit 1; }
  [ "$(cat "$state/assets/.gotg-crashwoc")" = 1 ] || { echo "no stamp after success"; exit 1; }
  [ -f "$state/assets/.gotg-derived" ] || { echo "no uninstall marker"; exit 1; }
  [ -f "$state/user/disc/.nuworld-disc" ] || { echo "the game cannot see the imported disc"; exit 1; }
  [ ! -e "$state/assets/iso" ] || { echo "the ISO was kept"; exit 1; }
  [ "$(cat "$state/user/saves/slot01.sav")" = save ] || { echo "the save was touched"; exit 1; }
  grep -qx 'window = "windowed"' "$toml" || { cat "$toml"; echo "no window mode written"; exit 1; }
  pics=$state/user/previews
  [ "$(readlink "$pics/coral.png")" = ${game}/share/crashwoc/previews/coral.png ] || { ls -l "$pics"; echo "no previews linked"; exit 1; }
  rm "$pics/coral.png" && echo mine >"$pics/coral.png" && ln -sfn /gone "$pics/farm.png"
  run
  [ "$(cat "$pics/coral.png")" = mine ] || { echo "the player's picture was replaced"; exit 1; }
  [ -f "$pics/farm.png" ] || { echo "a dead link was left"; exit 1; }

  printf 'version = 2\n\n[video]\nfog = 40\nwindow = "fullscreen"\n\n[audio]\nmaster_volume = 50\n' >"$toml"
  gotg_fullscreen=x run
  [ "$(grep -c '^window' "$toml")" -eq 1 ] || { cat "$toml"; echo "window written twice"; exit 1; }
  grep -qx 'window = "borderless"' "$toml" || { cat "$toml"; echo "full screen not written"; exit 1; }
  grep -qx 'master_volume = 50' "$toml" || { echo "another setting was lost"; exit 1; }
  [ "$(grep -c '^enabled = false$' "$toml")" -eq 1 ] || { cat "$toml"; echo "Discord not seeded off once"; exit 1; }
  printf 'version = 2\n\n[discord]\nenabled = true\n\n[video]\nwindow = "windowed"\n' >"$toml"
  run
  grep -qx 'enabled = true' "$toml" && ! grep -q 'enabled = false' "$toml" \
    || { cat "$toml"; echo "the player's Discord choice was overridden"; exit 1; }
  printf 'version = 2\n\n[discord]\n' >"$toml"
  run
  grep -A1 -x '\[discord\]' "$toml" | grep -qx 'enabled = false' || { cat "$toml"; echo "an empty [discord] was not seeded"; exit 1; }
  [ "$(wc -l <"$FAKE_RUNS")" -eq 3 ] || { echo "a stamped copy was imported again"; exit 1; }

  unset state
  if (cd "$TMPDIR" && ${pkgs.bash}/bin/bash -eu ${launch}) 2>/dev/null; then
    echo "an empty state ran"; exit 1
  fi

  # The real launcher, chdman and NuWorld. HOME is the build's, not a person's.
  export HOME=$TMPDIR/home
  mkdir -p "$HOME"
  st=$TMPDIR/real
  play() { # disc, GOTG_FULLSCREEN; what ran in $TMPDIR/trace
    GOTG_ENV_STATE=$st GOTG_FULLSCREEN=$2 strace -f -qq -s 4096 -e trace=execve -e signal=none \
      -o "$TMPDIR/trace" ${real}/bin/gotg-play "$1" >"$TMPDIR/out" 2>"$TMPDIR/err"
  }
  ran() { grep -F "execve(\"$1\"" "$TMPDIR/trace" | sed 's/^[0-9]* *//'; }

  for disc in blank-dvd blank-cd-mode1 blank-cd-mode2; do
    rm -rf "$st"
    if play ${discs}/$disc.chd 0; then cat "$TMPDIR/err"; echo "$disc: a blank disc played"; exit 1; fi
    case $disc in
      blank-dvd) tool=extractdvd image=$st/assets/iso/disc.iso ;;
      *) tool=extractcd image=$st/assets/iso/disc.cue ;;
    esac
    ran ${pkgs.mame-tools}/bin/chdman | grep -q "\"$tool\"" || { cat "$TMPDIR/trace"; echo "$disc: not $tool"; exit 1; }
    ran ${game}/bin/NuWorld | grep -qF "\"--import\", \"$image\"" || { cat "$TMPDIR/trace"; echo "$disc: NuWorld was not given $image"; exit 1; }
    # Past the arguments and the cue sheet, to the disc's own data.
    grep -q "import failed: not an ISO9660 image" "$TMPDIR/err" || { cat "$TMPDIR/err"; echo "$disc: never got to the disc"; exit 1; }
    grep -q "could not import Crash" "$TMPDIR/err" || { echo "$disc: no reason given"; exit 1; }
    [ ! -e "$st/assets" ] || { echo "$disc: a failed import left assets/ behind"; exit 1; }
    [ "$(ran ${game}/bin/NuWorld | grep -vc '"--import"')" -eq 0 ] || { echo "$disc: the game started"; exit 1; }
  done

  # The game itself, as imported: no display here, so it must stop at SDL.
  for fs in 0 1; do
    rm -rf "$st"
    mkdir -p "$st/assets/disc"
    echo 1 >"$st/assets/.gotg-crashwoc"
    if play ${discs}/blank-dvd.chd $fs; then echo "the game ran with no display"; exit 1; fi
    grep -q "SDL could not start" "$TMPDIR/err" || { cat "$TMPDIR/err"; echo "the game stopped before SDL"; exit 1; }
    ! grep -qE "needs a value|takes |needs a card" "$TMPDIR/err" || { cat "$TMPDIR/err"; echo "an argument was refused"; exit 1; }
    ran ${game}/bin/NuWorld | sed 's/^[^[]*\[//; s/\], .*//; s/^"//; s/"$//; s/", "/\n/g' | tail -n +2 >"$TMPDIR/argv"
    sed "s|@STATE@|$st|" ${expected} | cmp -s - "$TMPDIR/argv" \
      || { cat "$TMPDIR/argv"; echo "NuWorld did not get exactly the env's arguments"; exit 1; }
    want=windowed
    [ $fs = 0 ] || want=borderless
    grep -qx "window = \"$want\"" "$st/user/settings.toml" || { cat "$st/user/settings.toml"; echo "not $want"; exit 1; }
    grep -qx 'enabled = false' "$st/user/settings.toml" || { echo "Discord is not off"; exit 1; }
    # The download thread starts after the window, so it is not reached here;
    # what it would check is: every file present, in a folder it can write.
    [ -d "$st/user/previews" ] && [ ! -L "$st/user/previews" ] && [ -w "$st/user/previews" ] \
      || { echo "previews/ is not the game's own folder"; exit 1; }
    while read -r name size sha; do
      pic=$st/user/previews/$name
      [ "$(stat -L -c %s "$pic" 2>/dev/null)" = "$size" ] && [ "$(sha256sum <"$pic" | cut -d' ' -f1)" = "$sha" ] \
        || { ls -l "$st/user/previews"; echo "$name: missing or not the picture NuWorld wants, so it would download it"; exit 1; }
    done <${table}
    [ "$(wc -l <${table})" -gt 0 ] || { echo "no preview table read from NuWorld"; exit 1; }
    ! grep -h "previews:" "$TMPDIR/err" "$st"/user/*.log 2>/dev/null | grep -v "previews: all $(wc -l <${table}) in" \
      || { echo "NuWorld went for the previews"; exit 1; }
  done
  touch $out
''
