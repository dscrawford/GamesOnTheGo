# LodRecomp (Castlevania: Legacy of Darkness) as the launcher runs it, with a
# stand-in ROM: the real binary links and imports no network calls, and the
# built launcher starts it from its folder under $state with the ROM as its
# one argument. It takes that folder as its own (portable.txt), loads the
# window mode the launch set and refuses the stand-in by its hash, before it
# needs a display (there is none here).
{ pkgs, packages }:
let
  env = packages.env-n64-usa_castlevania_legacy_of_darkness;
  port = packages.lodrecomp;
  bin = "${port}/share/lodrecomp/LodRecomp";
in
pkgs.runCommand "check-lodrecomp"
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
    net="$(grep -E ' (socket|connect|getaddrinfo|gethostbyname|curl_easy_perform|popen|system)(@|$)' "$TMPDIR/imports" || true)"
    [ -z "$net" ] || fail "the binary now imports: $net"

    { printf '\x80\x37\x12\x40'; head -c 8192 /dev/zero; } >"$TMPDIR/standin.z64"
    export HOME=$TMPDIR/home
    # It opens an audio device before anything else.
    export SDL_AUDIODRIVER=dummy
    mkdir -p "$HOME"
    # Its console output is copied by a detached thread that an early exit
    # cuts short (on CI it often is), so its lines are read from the write()s
    # strace records, which the main thread makes before it moves on.
    # $1: GOTG_FULLSCREEN; $2: the window mode it must load.
    launch() {
      state=$TMPDIR/state$1
      data=$state/.config/LodRecomp
      GOTG_FULLSCREEN=$1 GOTG_ENV_STATE=$state timeout 120 strace -f -qq -s 4096 -e trace=execve,chdir,openat,write -e signal=none \
        -o "$TMPDIR/trace$1" ${env}/bin/gotg-play "$TMPDIR/standin.z64" >"$TMPDIR/out$1" 2>&1 || true
      ! grep -F execve "$TMPDIR/trace$1" | grep -qE 'retroarch"|/ares"' || fail "the platform's emulator started"
      grep -qF "execve(\"${bin}\", [\"${bin}\", \"$TMPDIR/standin.z64\"]" "$TMPDIR/trace$1" \
        || { cat "$TMPDIR/out$1"; grep execve "$TMPDIR/trace$1" | tail -5; fail "LodRecomp did not start with the ROM as its argument"; }
      grep -qF "chdir(\"$data\")" "$TMPDIR/trace$1" || fail "not started from its folder under the state"
      grep -qF "[CONFIG] Portable mode enabled: $data" "$TMPDIR/trace$1" \
        || { cat "$TMPDIR/out$1"; fail "it did not take its folder under the state"; }
      grep -qF "window=$2 " "$TMPDIR/trace$1" || { cat "$TMPDIR/out$1"; fail "it did not load window mode $2"; }
      grep -qF "[LodRecomp] Candidate ROM: $TMPDIR/standin.z64" "$TMPDIR/trace$1" \
        || { cat "$TMPDIR/out$1"; fail "it did not take the ROM it was given"; }
      grep -qF "[LodRecomp] ROM validation failed" "$TMPDIR/trace$1" \
        || { cat "$TMPDIR/out$1"; fail "it did not reach its ROM check"; }
      [ "$(jq -r .window_mode "$data/graphics.json")" = "$2" ] || fail "graphics.json does not say $2"
      [ ! -e "$HOME/.lodrecomp" ] && [ ! -e "$state/.lodrecomp" ] || fail "it wrote to ~/.lodrecomp"
      ! grep -F 'openat(' "$TMPDIR/trace$1" | grep -F '"${builtins.storeDir}/' | grep -qE 'O_WRONLY|O_RDWR|O_CREAT' \
        || fail "it wrote to the store"
    }
    launch 0 Windowed
    launch 1 Fullscreen
    touch $out
  ''
