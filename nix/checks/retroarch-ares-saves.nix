# Every cartridge platform that left ares plays its save set in ares' files:
# the real launcher packs the game's file into RetroArch's .srm, and the save
# RetroArch writes is back in that file after it exits, the old one kept. Its
# ares twin reads and writes the same file.
{ pkgs, packages }:
let
  inherit (pkgs) lib;
  # platform, ares' directory and file, a ROM name.
  cases = [
    [
      "nes"
      "Famicom"
      "ram"
      "game.nes"
    ]
    [
      "snes"
      "Super Famicom"
      "ram"
      "game.sfc"
    ]
    [
      "gb"
      "Game Boy"
      "ram"
      "game.gb"
    ]
    [
      "gbc"
      "Game Boy"
      "ram"
      "game.gbc"
    ]
    [
      "gba"
      "Game Boy Advance"
      "flash"
      "game.gba"
    ]
    [
      "genesis"
      "Mega Drive"
      "eeprom"
      "game.md"
    ]
    [
      "psx"
      "PlayStation"
      "card"
      "game.cue"
    ]
  ];
  retroarch = pkgs.writeShellScript "retroarch-writes" ''
    srm="$STATE/retroarch/saves/game.srm"
    cmp -s "$srm" "$OLD" || { echo "the .srm is not the ares file" >&2; exit 1; }
    cp "$NEW" "$srm"
  '';
  ares = pkgs.writeShellScript "ares-writes" ''
    f="$GOTG_ARES_STATE/saves/$DIR/game.$EXT"
    cmp -s "$f" "$NEW" || { echo "the twin did not get the set's save" >&2; exit 1; }
    cp "$OLD" "$f"
  '';
  one =
    c:
    let
      platform = lib.elemAt c 0;
      dir = lib.elemAt c 1;
      ext = lib.elemAt c 2;
      rom = lib.elemAt c 3;
    in
    ''
      echo "== ${platform}"
      export STATE=$TMPDIR/${platform} DIR=${lib.escapeShellArg dir} EXT=${ext}
      f="$STATE/saves/$DIR/game.$EXT"
      mkdir -p "''${f%/*}"
      cp "$OLD" "$f"
      GOTG_RETROARCH_BIN=${retroarch} GOTG_FULLSCREEN=0 GOTG_ENV_STATE="$STATE" \
        ${packages."env-${platform}"}/bin/gotg-play /nowhere/${rom} >launch.log 2>&1 \
        || { cat launch.log; fail "${platform}: the launch"; }
      cmp -s "$f" "$NEW" || { cat launch.log; fail "${platform}: RetroArch's save is not in the ares file"; }
      ls "$STATE/retroarch/kept"/game.$EXT.* >/dev/null 2>&1 || fail "${platform}: the replaced save was not kept"

      GOTG_ARES_BIN=${ares} GOTG_FULLSCREEN=0 GOTG_ENV_STATE="$TMPDIR/${platform}-ares" GOTG_ENV_SAVES="$STATE" \
        ${packages."env-${platform}-ares"}/bin/gotg-play /nowhere/${rom} >launch.log 2>&1 \
        || { cat launch.log; fail "${platform}-ares: the launch"; }
      cmp -s "$f" "$OLD" || fail "${platform}-ares: the save ares wrote is not back in the set"
    '';
in
pkgs.runCommand "check-retroarch-ares-saves" { } ''
  fail() { echo "FAIL: $*" >&2; exit 1; }
  export HOME=$TMPDIR OLD=$TMPDIR/old NEW=$TMPDIR/new
  head -c 8192 /dev/urandom >"$OLD"
  head -c 8192 /dev/urandom >"$NEW"
  ${lib.concatMapStrings one cases}
  touch $out
''
