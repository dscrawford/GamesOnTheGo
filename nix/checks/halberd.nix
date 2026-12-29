# HALBERD (Kirby 64) as the launcher runs it, with a stand-in ROM: the real
# binary links, still carries no update check, and the built launcher starts it
# with --data-dir under the state, --rom and --windowed or --fullscreen. It
# accepts every one of them, writes its data folder there and then refuses the
# stand-in by its SHA-1, before it opens a window (there is no display here).
# Player 1 is seeded on keyboard and controller, and the player's file is kept.
{ pkgs, packages }:
let
  env = packages.env-n64-usa_kirby_64_the_crystal_shards;
  port = packages.halberd;
  bin = "${port}/share/halberd/halberd-recomp";
in
pkgs.runCommand "check-halberd"
  {
    nativeBuildInputs = [
      pkgs.glibc.bin
      pkgs.binutils
      pkgs.strace
    ];
  }
  ''
    fail() { echo "FAIL: $*" >&2; exit 1; }

    missing="$(ldd ${bin} | grep 'not found' || true)"
    [ -z "$missing" ] || fail "unresolved: $missing"
    [ -e ${env}/share/gotg/native-port ] || fail "not marked a native port"
    # docs/ports.md: it reaches the network only from its Online menu, and
    # checks for no update. A release URL in the binary means one was added.
    strings ${bin} >"$TMPDIR/strings"
    ! grep -qE 'api\.github\.com|releases/latest|recomplauncher\.com/api' "$TMPDIR/strings" \
      || fail "the binary now names a release URL; re-check docs/ports.md"

    # Big-endian magic and the 4 KiB it reads at least, so the SHA-1 decides.
    { printf '\x80\x37\x12\x40'; head -c 8192 /dev/zero; } >"$TMPDIR/standin.z64"
    export HOME=$TMPDIR/home
    mkdir -p "$HOME"

    # $1: GOTG_FULLSCREEN; $2: the window flag the binary must get; $3: player 1's device.
    launch() {
      state=$TMPDIR/state$1
      data=$state/.config/halberd-recomp
      GOTG_FULLSCREEN=$1 GOTG_ENV_STATE=$state timeout 120 strace -f -qq -s 4096 -e trace=execve -e signal=none \
        -o "$TMPDIR/trace$1" ${env}/bin/gotg-play "$TMPDIR/standin.z64" >"$TMPDIR/out$1" 2>&1 || true
      ! grep -qE 'retroarch"|/ares"' "$TMPDIR/trace$1" || fail "the platform's emulator started"
      grep -qF "execve(\"${bin}\", [\"${bin}\", \"--data-dir\", \"$data\", \"--rom\", \"$TMPDIR/standin.z64\", \"$2\"]" "$TMPDIR/trace$1" \
        || { cat "$TMPDIR/out$1"; grep execve "$TMPDIR/trace$1" | tail -5; fail "halberd-recomp did not start with --data-dir, --rom and $2"; }
      ! grep -q 'unknown option' "$TMPDIR/out$1" || { cat "$TMPDIR/out$1"; fail "halberd-recomp refused an option"; }
      grep -qF "is not the US Kirby 64 dump" "$TMPDIR/out$1" \
        || { cat "$TMPDIR/out$1"; fail "halberd-recomp did not reach its ROM check"; }
      [ -f "$data/settings.toml" ] || fail "--data-dir not honoured"
      grep -qF "players $3 controller controller controller" "$TMPDIR/out$1" \
        || { grep -F settings "$TMPDIR/out$1"; fail "player 1 is not on $3"; }
    }
    # The first launch seeds player 1 on keyboard and controller, so a lone pad
    # is player 1; a settings.toml already there is the player's and stays.
    launch 0 --windowed both
    mkdir -p "$TMPDIR/state1/.config/halberd-recomp"
    printf '[input]\nplayer_1 = "keyboard"\n' >"$TMPDIR/state1/.config/halberd-recomp/settings.toml"
    launch 1 --fullscreen keyboard
    touch $out
  ''
