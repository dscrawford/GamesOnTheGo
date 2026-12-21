# env-n64-ares plays env-n64's save set: ares' files are copied in before ares
# starts and back after, byte for byte, keeping whatever a copy replaces; its
# save states stay in its own state, and those env-n64 made under ares are
# carried over once.
{ pkgs, packages }:
let
  # Stands in for ares: writes a save and a state as ares names them.
  fakeAres = pkgs.writeShellScript "fake-ares" ''
    d="$GOTG_ARES_STATE/saves/Nintendo 64"
    cmp -s "$d/game.eeprom" "$SHARED/saves/Nintendo 64/game.eeprom" || { echo "not copied in" >&2; exit 3; }
    printf '\x01%.0s' $(seq 512) >"$d/game.eeprom"
    echo state >"$d/game.bs1"
  '';
in
pkgs.runCommand "check-n64-ares-twin" { } ''
  fail() { echo "FAIL: $*" >&2; exit 1; }
  export SHARED=$TMPDIR/shared HOME=$TMPDIR
  own="$TMPDIR/own"
  mkdir -p "$SHARED/saves/Nintendo 64"
  head -c 512 /dev/zero | tr '\0' '\377' >"$SHARED/saves/Nintendo 64/game.eeprom"
  head -c 2048 /dev/urandom >"$SHARED/saves/Nintendo 64/other.eeprom"
  cp -p "$SHARED/saves/Nintendo 64/other.eeprom" other.before
  cp -p "$SHARED/saves/Nintendo 64/game.eeprom" game.before
  echo old-ares >"$SHARED/saves/Nintendo 64/game.bs2"
  mkdir -p "$own/saves/Nintendo 64"
  echo twin >"$own/saves/Nintendo 64/other.bs1"
  echo from-env-n64 >"$SHARED/saves/Nintendo 64/other.bs1"

  GOTG_ARES_BIN=${fakeAres} GOTG_FULLSCREEN=0 GOTG_ENV_STATE="$own" GOTG_ENV_SAVES="$SHARED" \
    ${packages.env-n64-ares}/bin/gotg-play /nowhere/game.z64 || fail "launch: $?"

  [ "$(od -An -tx1 -v "$SHARED/saves/Nintendo 64/game.eeprom" | tr -d ' \n')" = "$(printf '01%.0s' $(seq 512))" ] \
    || fail "the save ares wrote is not back in the set"
  cmp "$SHARED/saves/Nintendo 64/other.eeprom" other.before || fail "a 2 KiB save not played changed"
  [ "$(stat -c %Y "$SHARED/saves/Nintendo 64/other.eeprom")" = "$(stat -c %Y other.before)" ] \
    || fail "a save not played was rewritten"
  kept=$(ls "$own/ares/kept"/game.eeprom.* 2>/dev/null | head -1)
  [ -n "$kept" ] && cmp "$kept" game.before || fail "the replaced save was not kept"
  [ ! -e "$SHARED/saves/Nintendo 64/game.bs1" ] || fail "a save state reached the set"
  [ -e "$own/saves/Nintendo 64/game.bs1" ] || fail "the save state is not in env-n64-ares' state"
  [ "$(cat "$own/saves/Nintendo 64/game.bs2")" = old-ares ] || fail "env-n64's old ares state was not carried over"
  [ "$(cat "$own/saves/Nintendo 64/other.bs1")" = twin ] || fail "a state the twin had was replaced"
  touch $out
''
