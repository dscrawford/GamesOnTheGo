# Jet Force Gemini: Recompiled as the launcher runs it, with a stand-in ROM: the
# built launcher stages the real binary's copy in its folder under $state and
# starts it with --rom and --skip-launcher. It refuses the stand-in by its
# hash before it needs a display (there is none here), and writes nothing to
# the store.
{ pkgs, packages }:
let
  env = packages.env-n64-usa_jet_force_gemini;
  port = packages.jetforcegeminirecomp;
  share = "${port}/share/jetforcegeminirecomp";
in
pkgs.runCommand "check-jetforcegemini-recomp"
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

    missing="$(ldd ${share}/JetForceGeminiRecompiled | grep 'not found' || true)"
    [ -z "$missing" ] || fail "unresolved: $missing"
    [ -e ${env}/share/gotg/native-port ] || fail "not marked a native port"

    # docs/ports.md: its only network is curl (popen) for the update check,
    # which the launch turns off. A bump that links a socket call is news.
    nm -D --undefined-only ${share}/JetForceGeminiRecompiled >"$TMPDIR/imports"
    net="$(grep -E ' (socket|connect|getaddrinfo|gethostbyname|curl_easy_perform)(@|$)' "$TMPDIR/imports" || true)"
    [ -z "$net" ] || fail "the binary now imports: $net"

    { printf '\x80\x37\x12\x40'; head -c 8192 /dev/zero; } >"$TMPDIR/standin.z64"
    export HOME=$TMPDIR/home
    # It needs an audio device before it gets to the ROM.
    export SDL_AUDIODRIVER=dummy
    mkdir -p "$HOME"

    # $1: GOTG_FULLSCREEN; $2: the wm_option graphics.json must then hold.
    launch() {
      state=$TMPDIR/state$1
      game=$state/.config/JetForceGeminiRecompiled
      GOTG_FULLSCREEN=$1 GOTG_ENV_STATE=$state timeout 120 strace -f -qq -s 4096 -e trace=execve,chdir,openat -e signal=none \
        -o "$TMPDIR/trace$1" ${env}/bin/gotg-play "$TMPDIR/standin.z64" >"$TMPDIR/out$1" 2>&1 || true
      ! grep -F execve "$TMPDIR/trace$1" | grep -qE 'retroarch"|/ares"' || fail "the platform's emulator started"
      grep -qF "execve(\"$game/JetForceGeminiRecompiled\", [\"$game/JetForceGeminiRecompiled\", \"--rom\", \"$TMPDIR/standin.z64\", \"--skip-launcher\"]" "$TMPDIR/trace$1" \
        || { cat "$TMPDIR/out$1"; grep execve "$TMPDIR/trace$1" | tail -5; fail "the port did not start from its copy with --rom and --skip-launcher"; }
      grep -qF "chdir(\"$game\")" "$TMPDIR/trace$1" || fail "it did not run from its folder under the state"
      cmp -s ${share}/JetForceGeminiRecompiled "$game/JetForceGeminiRecompiled" || fail "the copy is not the packaged binary"
      [ "$(readlink "$game/assets")" = ${share}/assets ] || fail "assets/ not linked into its folder"
      grep -qF -- "--rom $TMPDIR/standin.z64: REJECTED" "$TMPDIR/out$1" \
        || { cat "$TMPDIR/out$1"; fail "the port did not reach its ROM check"; }
      grep -qx 'check_for_updates=0' "$game/jfg_launcher.txt" || fail "the update check is on"
      grep -qx 'show_official_pack=0' "$game/jfg_launcher.txt" || fail "the HD pack lookup is on"
      grep -qx 'language=' "$game/jfg_language.txt" || fail "no language saved: it would ask first"
      [ "$(jq -r .wm_option "$game/graphics.json")" = "$2" ] || fail "graphics.json does not say $2"
      ! grep -F 'openat(' "$TMPDIR/trace$1" | grep -F '"${builtins.storeDir}/' | grep -qE 'O_WRONLY|O_RDWR|O_CREAT' \
        || fail "it wrote to the store"
    }
    launch 0 Windowed
    launch 1 Fullscreen
    touch $out
  ''
