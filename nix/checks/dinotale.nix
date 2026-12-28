# DinoTale (Yoshi's Story) as the launcher runs it, with a stand-in ROM: the
# real binary links and imports no network calls, and the built launcher starts
# it from $state with --rom, --play and --windowed or --fullscreen. It accepts
# every one, writes its data folder under $state and refuses the stand-in by
# its hash, before it needs a display (there is none here).
{ pkgs, packages }:
let
  env = packages.env-n64-usa_yoshis_story;
  port = packages.dinotale;
  bin = "${port}/share/dinotale/DinoTale";
in
pkgs.runCommand "check-dinotale"
  {
    nativeBuildInputs = [
      pkgs.glibc.bin
      pkgs.binutils
      pkgs.strace
      pkgs.jq
    ];
  }
  ''
    fail() { echo "FAIL: $*" >&2; exit 1; }

    missing="$(ldd ${bin} | grep 'not found' || true)"
    [ -z "$missing" ] || fail "unresolved: $missing"
    [ -e ${env}/share/gotg/native-port ] || fail "not marked a native port"

    # docs/ports.md says it opens no connection: it must import none of these.
    nm -D --undefined-only ${bin} >"$TMPDIR/imports"
    net="$(grep -E ' (socket|connect|getaddrinfo|gethostbyname|curl_easy_perform)(@|$)' "$TMPDIR/imports" || true)"
    [ -z "$net" ] || fail "the binary now imports: $net"

    # Big-endian magic and enough bytes that the hash decides.
    { printf '\x80\x37\x12\x40'; head -c 8192 /dev/zero; } >"$TMPDIR/standin.z64"
    export HOME=$TMPDIR/home
    mkdir -p "$HOME"

    # $1: GOTG_FULLSCREEN; $2: the window flag the binary must get.
    launch() {
      state=$TMPDIR/state$1
      data=$state/.config/dinotale
      GOTG_FULLSCREEN=$1 GOTG_ENV_STATE=$state timeout 120 strace -f -qq -s 4096 -e trace=execve,chdir -e signal=none \
        -o "$TMPDIR/trace$1" ${env}/bin/gotg-play "$TMPDIR/standin.z64" >"$TMPDIR/out$1" 2>&1 || true
      ! grep -F execve "$TMPDIR/trace$1" | grep -qE 'retroarch"|/ares"' || fail "the platform's emulator started"
      grep -qF "execve(\"${bin}\", [\"${bin}\", \"--rom\", \"$TMPDIR/standin.z64\", \"--play\", \"$2\"]" "$TMPDIR/trace$1" \
        || { cat "$TMPDIR/out$1"; grep execve "$TMPDIR/trace$1" | tail -5; fail "DinoTale did not start with --rom, --play and $2"; }
      grep -qF "chdir(\"$state\")" "$TMPDIR/trace$1" || fail "not started from its state"
      [ "$(readlink "$state/assets")" = ${port}/share/dinotale/assets ] || fail "assets/ not linked into its state"
      ! grep -q 'Unknown option\|needs a value' "$TMPDIR/out$1" || { cat "$TMPDIR/out$1"; fail "DinoTale refused an option"; }
      grep -qF "isn't Yoshi's Story (USA)." "$TMPDIR/out$1" \
        || { cat "$TMPDIR/out$1"; fail "DinoTale did not reach its ROM check"; }
      [ -f "$data/graphics.json" ] || fail "its settings are not under the state's .config/dinotale"
      [ "$(jq -r .version "$data/controls.json")" = 3 ] || fail "no controls seeded"
      [ ! -e ${port}/share/dinotale/portable.txt ] || fail "portable mode in the store"
    }
    launch 0 --windowed
    launch 1 --fullscreen
    touch $out
  ''
