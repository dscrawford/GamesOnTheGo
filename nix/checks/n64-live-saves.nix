# A mid-session save reaches ares' files (what the watcher pushes) while
# RetroArch still runs: the real launcher, a RetroArch that writes and waits.
{ pkgs, packages }:
let
  retroarch = pkgs.writeShellScript "retroarch-writes-and-waits" ''
    srm="$STATE/retroarch/saves/game.srm"
    [ -f "$srm" ] || { echo "no .srm packed before RetroArch" >&2; exit 1; }
    dd if="$NEW" of="$srm" conv=notrunc status=none
    for _ in $(seq 90); do [ -e "$DONE" ] && exit 0; sleep 1; done
    echo "never told to quit" >&2
  '';
in
pkgs.runCommand "check-n64-live-saves" { } ''
  fail() { echo "FAIL: $*" >&2; exit 1; }
  export HOME=$TMPDIR STATE=$TMPDIR/state NEW=$TMPDIR/new DONE=$TMPDIR/done
  eeprom="$STATE/saves/Nintendo 64/game.eeprom"
  mkdir -p "''${eeprom%/*}"
  head -c 512 /dev/zero >"$eeprom"
  head -c 512 /dev/urandom >"$NEW"
  GOTG_RETROARCH_BIN=${retroarch} GOTG_FULLSCREEN=0 GOTG_ENV_STATE="$STATE" \
    ${packages.env-n64}/bin/gotg-play /nowhere/game.z64 >launch.log 2>&1 &
  launcher=$!
  for i in $(seq 60); do
    cmp -s "$eeprom" "$NEW" && break
    kill -0 $launcher 2>/dev/null || { cat launch.log; fail "the launcher ended first"; }
    sleep 1
  done
  cmp -s "$eeprom" "$NEW" || { cat launch.log; fail "after $i s of play the ares file still lacks the save"; }
  kill -0 $launcher || fail "RetroArch had already quit"
  echo "in the ares file after $i s, RetroArch still running"
  touch "$DONE"
  wait $launcher || { cat launch.log; fail "the launcher failed"; }
  cmp -s "$eeprom" "$NEW" || fail "the exit's unpack lost the save"
  touch $out
''
