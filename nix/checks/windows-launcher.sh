#!/usr/bin/env bash
# gotg.exe under Wine (checks.windowsLauncher): --version, and a game's exe
# (gotg.exe with a spec appended) run from a Downloads folder against the real
# service -- a token login on a pipe, gotg.exe installed into bin\, the
# emulator fetched into the tool store, the download, the seed config and an
# ini action, the "emulator" (a second gotg.exe, asked for --help) started and
# waited on -- then an update of the game and of gotg.exe itself.
#   $1 gotg.exe   $2 gotg-proxy   $3 wine   $4 scratch directory
set -euo pipefail
exe="$1" proxy="$2" wine="$3" work="$4"

export WINEPREFIX="$work/prefix" WINEDEBUG=-all WINEDLLOVERRIDES="mscoree,mshtml="
mkdir -p "$WINEPREFIX"
fail() {
  echo "FAIL: $*" >&2
  [[ ! -f "$work/service.log" ]] || tail -n 30 "$work/service.log" >&2
  exit 1
}
# Z: is Wine's view of /: a Unix path as gotg.exe sees it.
winpath() { printf 'Z:%s' "${1//\//\\}"; }
dl="$work/home/Downloads (1)"
game_exe="$dl/gotg-n64.usa.a_game.exe"
gotg() { "$wine" "$game_exe" "$@" 2>"$work/stderr"; }
bin() { "$wine" "$work/local/bin/gotg.exe" "$@" 2>"$work/stderr"; }

version="$("$wine" "$exe" --version 2>/dev/null | tr -d '\r')"
[[ "$version" == "gotg "*"(x86_64-windows)" ]] || fail "--version said: $version"
echo "ok: $version"

# The service, as the client tests run it.
port="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
url="http://127.0.0.1:$port"
mkdir -p "$work/library/n64" "$work/files" "$work/state"
env PORT="$port" GOTG_PROXY_TOKEN=test-token GOTG_INDEX_TOKEN=index-token \
  GOTG_SAVES_DIR="$work/saves" GOTG_FILES_DIR="$work/files" GOTG_LIBRARY_ROOTS="$work/library" \
  GOTG_CATALOG_DB="$work/state/catalog.db" GOTG_TOKENS_DB="$work/state/tokens.db" \
  GOTG_ART_DIR="$work/art" GOTG_LOGS_DIR="$work/logs" GOTG_PORTS_DIR="$work/ports" \
  GOTG_ADMIN_TOKEN=admin-token GOTG_LIBRARY_TOKEN=library-token \
  "$proxy" >"$work/service.log" 2>&1 &
trap 'kill $! 2>/dev/null || true' EXIT
for _ in $(seq 100); do
  curl -fs -o /dev/null "$url/healthz" && break
  sleep 0.2
done
curl -fs -o /dev/null "$url/healthz" || fail "the service did not start"

name="A Game (USA).z64"
printf 'N64 ROM BYTES' >"$work/library/n64/$name"
sha="$(sha256sum "$work/library/n64/$name" | cut -d' ' -f1)"
jq -n --arg n "$name" --arg p "$work/library/n64/$name" --arg sha "$sha" \
  '{handler: "single_file", title: "A Game",
    files: [{name: $n, path: $p, size_bytes: 13, mtime: 1700000000, sha256: $sha}]}' |
  curl -fsS -X PUT -H "Authorization: Bearer index-token" --data-binary @- \
    "$url/catalog/n64/usa.a_game" >/dev/null

# The emulator, as a tool on the server: a zip of a second gotg.exe.
mkdir -p "$work/tool" "$dl"
cp --no-preserve=mode "$exe" "$work/tool/emu.exe"
python3 - "$work/tool" "$work/emu.zip" <<'PY'
import sys, zipfile, pathlib
with zipfile.ZipFile(sys.argv[2], "w") as z:
    z.write(pathlib.Path(sys.argv[1]) / "emu.exe", "emu.exe")
PY
tsha="$(sha256sum "$work/emu.zip" | cut -d' ' -f1)" tsize="$(stat -c %s "$work/emu.zip")"
tool="emu-1-${tsha:0:8}"
curl -fsS -X PUT -H "Authorization: Bearer test-token" --data-binary @"$work/emu.zip" \
  "$url/ports/tools/$tool" >/dev/null || fail "the service refused the tool"

# spec <args json>: the game's spec, naming that tool.
spec() {
  jq -n --arg url "$url" --arg n "$name" --arg sha "$sha" --arg tsha "$tsha" --argjson tsize "$tsize" \
    --argjson args "$1" '{
    version: 1, server: $url, files_urls: [$url], attr: "env-n64", variant: "",
    output: "n64.usa.a_game",
    game: {id: "usa.a_game", platform: "n64", handler: "single_file", title: "A Game",
           files: [{name: $n, size_bytes: 13, sha256: $sha}]},
    windows: {
      version: 2, name: "env-n64", exe: "{emulator}/emu.exe", emulator: "emu",
      tools: [{name: "emu", version: "1", kind: "zip", sha256: $tsha, size: $tsize}],
      args: $args, fullscreen_flag: "--fullscreen", env: {},
      config_files: {"Ares/settings.bml": "seeded\n"},
      actions: [{ini: {file: "{state}/User/Dolphin.ini", section: "AutoUpdate", key: "UpdateTrack", value: ""}}],
      saves: ["saves/**"], settings: [], excludes: [], states: null, saves_dirs: ["saves"],
      saves_of: null, keys: null, firmware: null}}'
}
# seal <launcher> <spec> <out>: gotg.exe with the spec after it, as bundle.nix does.
seal() {
  python3 - "$@" <<'PY'
import sys
exe, spec, out = sys.argv[1:]
raw = open(spec, "rb").read()
open(out, "wb").write(open(exe, "rb").read() + raw + len(raw).to_bytes(8, "little") + b"GOTGSPEC")
PY
}
push_build() {
  curl -fsS -X PUT -H "Authorization: Bearer test-token" --data-binary @"$1" \
    "$url/ports/n64.usa.a_game/win" >/dev/null || fail "the service refused the build"
}
spec '["--help", "{fullscreen}", "--setting", "Paths/Saves={state}/saves/", "{target}"]' >"$work/spec1.json"
seal "$exe" "$work/spec1.json" "$game_exe"
push_build "$game_exe"

GOTG_CONFIG_DIR="$(winpath "$work/appdata")" GOTG_LOCAL_DIR="$(winpath "$work/local")"
export GOTG_CONFIG_DIR GOTG_LOCAL_DIR
state="$(winpath "$work/local/env/env-n64")"
target="$(winpath "$work/local/games/n64/$name")"
emu="$(winpath "$work/local/tools/$tool/emu.exe")"

gotg </dev/null && fail "launch before login succeeded"
grep -q "gotg login" "$work/stderr" || fail "not logged in: $(cat "$work/stderr")"
cmp "$exe" "$work/local/bin/gotg.exe" || fail "the game's exe did not install gotg.exe"

echo test-token | gotg login --token || fail "login: $(cat "$work/stderr")"
jq -e --arg url "$url" '.url == $url and .token == "test-token"' "$work/appdata/api.json" >/dev/null ||
  fail "api.json: $(cat "$work/appdata/api.json")"

# Run from Downloads, with a cwd that is neither it nor the install.
(cd "$work" && gotg -- --extra </dev/null >"$work/stdout") || fail "launch: $(cat "$work/stderr")"
cmp "$work/library/n64/$name" "$work/local/games/n64/$name" || fail "the download differs"
grep -q "^usage: gotg" "$work/stdout" || fail "the emulator did not run: $(cat "$work/stdout")"
grep -q "fetching $tool" "$work/stderr" || fail "the tool was not fetched: $(cat "$work/stderr")"
[[ -f "$work/local/tools/$tool/.gotg-tool.json" ]] || fail "no tool in the store"
[[ -d "$work/local/env/env-n64/saves" ]] || fail "no saves dir"
[[ "$(cat "$work/local/env/env-n64/Ares/settings.bml")" == seeded ]] || fail "not seeded"
[[ "$(tr -d '\r' <"$work/local/env/env-n64/User/Dolphin.ini")" == "$(printf '[AutoUpdate]\nUpdateTrack = ')" ]] ||
  fail "ini: $(cat "$work/local/env/env-n64/User/Dolphin.ini")"
echo "ok: launched under Wine from $dl"

# The dry run: Windows paths, backslashes, the literal slashes kept.
out="$(bin play n64.usa.a_game --dry-run | tr -d '\r')" || fail "dry run: $(cat "$work/stderr")"
echo "$out"
want="run: $emu --help --fullscreen --setting Paths/Saves=$state/saves/ \"$target\""
grep -qxF "$want" <<<"$out" || fail "dry run, wanted: $want"
out="$(bin play n64.usa.a_game --dry-run --windowed | tr -d '\r')" || fail "windowed dry run"
grep -q -- "--fullscreen" <<<"$out" && fail "--windowed kept the flag"

# A new build whose gotg.exe differs (bytes after the PE image, which Windows
# ignores): the game and the tool stay, gotg.exe is swapped and run again.
game_stamp="$(stat -c '%i %Y' "$work/local/games/n64/$name")"
tool_stamp="$(stat -c '%i %Y' "$work/local/tools/$tool/emu.exe")"
cp --no-preserve=mode "$exe" "$work/newer.exe"
printf 'a newer gotg' >>"$work/newer.exe"
spec '["--help", "{fullscreen}", "--v2", "{target}"]' >"$work/spec2.json"
seal "$work/newer.exe" "$work/spec2.json" "$work/build2.exe"
push_build "$work/build2.exe"
GOTG_NO_UPDATE=1 bin play n64.usa.a_game </dev/null >/dev/null || fail "no-update launch: $(cat "$work/stderr")"
grep -q "newer build" "$work/stderr" && fail "GOTG_NO_UPDATE=1 still updated"
bin play n64.usa.a_game </dev/null >"$work/stdout" || fail "update launch: $(cat "$work/stderr")"
grep -q "gotg updated itself; starting the new one" "$work/stderr" || fail "no self-update: $(cat "$work/stderr")"
grep -q "gotg: fetching " "$work/stderr" && fail "the update fetched the game or the tool: $(cat "$work/stderr")"
cmp "$work/newer.exe" "$work/local/bin/gotg.exe" || fail "gotg.exe was not replaced"
grep -q "^usage: gotg" "$work/stdout" || fail "the new gotg.exe did not start the game"
[[ "$(stat -c '%i %Y' "$work/local/games/n64/$name")" == "$game_stamp" ]] || fail "the update touched the game"
[[ "$(stat -c '%i %Y' "$work/local/tools/$tool/emu.exe")" == "$tool_stamp" ]] || fail "the update touched the tool"
out="$(bin play n64.usa.a_game --dry-run | tr -d '\r')" || fail "dry run after the update"
grep -q -- "--v2" <<<"$out" || fail "the new build's command line: $out"
[[ ! -e "$work/local/bin/gotg.exe.old" ]] || fail "gotg.exe.old outlived the next start"
echo "ok: updated the game and gotg.exe under Wine"
