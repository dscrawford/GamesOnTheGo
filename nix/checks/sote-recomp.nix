# SotE-Recomp as the launcher runs it, with a stand-in ROM: the real binary
# links and imports no network calls, and the built launcher starts its copy
# in $state with the ROM as its one argument. From there it keeps its files
# beside that copy (portable layout), not in the store, and refuses the
# stand-in by its hash before it needs a display (there is none here).
{ pkgs, packages }:
let
  env = packages.env-n64-usa_star_wars_shadows_of_the_empire_rev2;
  port = packages.soterecomp;
  bin = "${port}/share/soterecomp/sote_recomp";
in
pkgs.runCommand "check-sote-recomp"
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

    # $1: GOTG_FULLSCREEN; $2: the "borderless" it must find.
    launch() {
      state=$TMPDIR/state$1
      run=$state/.config/sote
      GOTG_FULLSCREEN=$1 GOTG_ENV_STATE=$state timeout 120 strace -f -qq -s 4096 -e trace=execve -e signal=none \
        -o "$TMPDIR/trace$1" ${env}/bin/gotg-play "$TMPDIR/standin.z64" >"$TMPDIR/out$1" 2>&1 || true
      ! grep -F execve "$TMPDIR/trace$1" | grep -qE 'retroarch"|/ares"' || fail "the platform's emulator started"
      grep -qF "execve(\"$run/sote_recomp\", [\"$run/sote_recomp\", \"$TMPDIR/standin.z64\"]" "$TMPDIR/trace$1" \
        || { cat "$TMPDIR/out$1"; grep execve "$TMPDIR/trace$1" | tail -5; fail "its copy did not start with the ROM"; }
      cmp -s ${bin} "$run/sote_recomp" || fail "the copy in its state is not the packaged binary"
      [ "$(readlink "$run/textures")" = ${port}/share/soterecomp/textures ] || fail "textures/ not linked"
      [ -w "$run/Sdata/UI/fonts.ini" ] || fail "Sdata/ is not writable"
      [ "$(jq .borderless "$run/sote_options.json")" = "$2" ] || fail "borderless is not $2"
      # Portable layout: its log is beside the copy, so its settings are too.
      grep -qF "[sote] ROM validation failed" "$run/logs/sote-latest-errors.log" \
        || { cat "$TMPDIR/out$1" "$run"/logs/*; fail "it did not reach its ROM check from its state"; }
      [ -d "$run/saves" ] || { ls -la "$run"; fail "its saves are not beside its copy"; }
    }
    launch 0 false
    launch 1 true
    touch $out
  ''
