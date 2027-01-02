#!/usr/bin/env bats
# `gotg play` through a library flake (docs/nix-games.md): with one
# configured, a game is its Nix output -- built into a GC root of its own and
# run -- so the picker and Steam, which both run `gotg play`, play games the
# Nix way without knowing it. The catalog is still the client's cache, which
# the picker searches; the library's pin follows it when a game is newer.

bats_require_minimum_version 1.5.0

load helper

setup() {
  setup_env
  start_saves_service
  write_api_config
  export GOTG_ENV_DIR="$TEST_TMP/env"
  mkdir -p "$GOTG_ENV_DIR"
  : >"$GOTG_ENV_DIR/n64.nix"
  mkdir -p "$TEST_TMP/data"
  echo '{}' >"$TEST_TMP/data/overrides.json"
  export GOTG_DATA="$TEST_TMP/data"
  add_game n64 "usa.zelda.z64" "rom" "Zelda"
  gotg refresh
  export GOTG_LIBRARY="$TEST_TMP/library"
  mkdir -p "$GOTG_LIBRARY"
  : >"$GOTG_LIBRARY/flake.nix"
  library_nix
}

teardown() {
  stop_saves_service
}

GAMES() { printf '%s/games' "$GOTG_STATE_DIR"; }

# A nix that builds a game's app into the -o root -- an app that says which
# game it is -- and records every call. LIBRARY_LACKS names an attribute the
# pinned catalog does not have until `flake update catalog`; NIX_OFFLINE fails
# every build.
library_nix() {
  export NIX_LOG="$TEST_TMP/nix.log" GOTG_NIX="$TEST_TMP/bin/nix" SHIM_BASH
  SHIM_BASH="$(command -v bash)"
  mkdir -p "$TEST_TMP/bin"
  cat >"$GOTG_NIX" <<'SHIM'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$NIX_LOG"
printf '%s\n' "${NIX_CONFIG:-}" >>"$TEST_TMP/nix-config.log"
if [[ "$1 $2" == "flake update" ]]; then
  : >"$TEST_TMP/catalog-updated"
  exit 0
fi
[[ "$1" != registry ]] || exit 0
[[ -z "${NIX_OFFLINE:-}" ]] || exit 1
out="" prev="" installable=""
for arg in "$@"; do
  [[ "$prev" == "-o" ]] && out="$arg"
  [[ "$arg" == *"#"* ]] && installable="$arg"
  prev="$arg"
done
if [[ -z "$out" && "$1" == build && "$*" == *--print-out-paths* ]]; then
  mkdir -p "$TEST_TMP/store/${installable#*#}/bin"
  echo "$TEST_TMP/store/${installable#*#}"
  exit 0
fi
if [[ -z "$out" && "$1" == build && -e "$2" ]]; then exit 0; fi
if [[ "$1" == build && "$2" == "$TEST_TMP/store/"* ]]; then rm -rf "$out"; ln -sfn "$2" "$out"; exit 0; fi
[[ -n "$out" ]] || exit 1
if [[ -n "${LIBRARY_LACKS:-}" && "$installable" == *"#$LIBRARY_LACKS" && ! -e "$TEST_TMP/catalog-updated" ]]; then
  echo "error: flake does not provide attribute '$LIBRARY_LACKS'" >&2
  exit 1
fi
if [[ -n "${LIBRARY_GONE:-}" && "$installable" == *"#$LIBRARY_GONE" ]]; then
  echo "error: flake does not provide attribute '$LIBRARY_GONE'" >&2
  exit 1
fi
if [[ -n "${LIBRARY_STALE:-}" && ! -e "$TEST_TMP/catalog-updated" ]]; then
  echo "error: mismatch in field 'narHash' of input '{\"type\":\"file\",\"url\":\"https://gotg.example/catalog\"}'" >&2
  exit 1
fi
rm -rf "$out"; mkdir -p "$out/bin"
printf '#!%s\necho "%s ran with: $*"\nprintf "%%s|%%s\\n" "${GOTG_GAME-}" "${GOTG_BUILD-unset}" >"$TEST_TMP/build.env"\n' "$SHIM_BASH" "${installable#*#}" >"$out/bin/gotg-game"
chmod +x "$out/bin/gotg-game"
SHIM
  sed -i "1s|.*|#!$SHIM_BASH|" "$GOTG_NIX"
  chmod +x "$GOTG_NIX"
}

@test "a game is its library's output, built into a root of its own and run" {
  gotg play usa.zelda --fullscreen
  [ "$status" -eq 0 ]
  grep -qF "build $GOTG_LIBRARY#n64.usa.zelda -o $(GAMES)/n64.usa.zelda" "$NIX_LOG"
  [[ "$output" == *"n64.usa.zelda ran with: --fullscreen"* ]]
  [ -x "$(GAMES)/n64.usa.zelda/bin/gotg-game" ]
}

# The catalog is a private flake input, fetched with the token login keeps
# in a netrc. A nix.conf that is not the user's to write (Home Manager's, in
# the store) never named it, and a build died on the catalog's 401: so every
# nix this runs is handed the netrc, unless Nix has one of its own.
@test "a build is handed the netrc login keeps" {
  export GOTG_SYSTEM_NETRC="$TEST_TMP/no-system-netrc"
  printf 'machine 127.0.0.1 login gotg password tok\n' >"$GOTG_CONFIG_DIR/netrc"
  gotg play usa.zelda
  [ "$status" -eq 0 ]
  grep -qx "netrc-file = $GOTG_CONFIG_DIR/netrc" "$TEST_TMP/nix-config.log"
}

@test "a netrc Nix already reads is not hidden behind ours" {
  export GOTG_SYSTEM_NETRC="$TEST_TMP/system-netrc"
  : >"$GOTG_SYSTEM_NETRC"
  printf 'machine 127.0.0.1 login gotg password tok\n' >"$GOTG_CONFIG_DIR/netrc"
  gotg play usa.zelda
  [ "$status" -eq 0 ]
  ! grep -q "netrc-file" "$TEST_TMP/nix-config.log"
}

@test "no netrc, nothing handed" {
  export GOTG_SYSTEM_NETRC="$TEST_TMP/no-system-netrc"
  rm -f "$GOTG_CONFIG_DIR/netrc"
  gotg play usa.zelda
  [ "$status" -eq 0 ]
  ! grep -q "netrc-file" "$TEST_TMP/nix-config.log"
}

@test "a variant is an attribute of its game" {
  printf '{}' >"$GOTG_ENV_DIR/n64.nix"
  mkdir -p "$GOTG_ENV_DIR/games/n64"
  : >"$GOTG_ENV_DIR/games/n64/usa.zelda.rando.nix"
  gotg play usa.zelda rando
  [ "$status" -eq 0 ]
  grep -qF "build $GOTG_LIBRARY#n64.usa.zelda.rando -o $(GAMES)/n64.usa.zelda.rando" "$NIX_LOG"
}

# Steam's entry for GTA VI is `gotg play <id>`, no variant: it ran plain larp,
# which crashes at +0x4dcbc9d, while the picker and the stream offered vodka.
@test "a game whose plain build does not run plays its default variant" {
  mkdir -p "$GOTG_ENV_DIR/games/n64"
  : >"$GOTG_ENV_DIR/games/n64/usa.zelda.rando.nix"
  printf '{"plain_runs": false, "default_variant": "rando"}' >"$GOTG_ENV_DIR/games/n64/usa.zelda.json"
  gotg play usa.zelda
  [ "$status" -eq 0 ]
  [[ "$output" == *"n64.usa.zelda.rando ran with:"* ]]
}

@test "a default variant does not move a game whose plain build runs" {
  mkdir -p "$GOTG_ENV_DIR/games/n64"
  : >"$GOTG_ENV_DIR/games/n64/usa.zelda.rando.nix"
  printf '{"default_variant": "rando"}' >"$GOTG_ENV_DIR/games/n64/usa.zelda.json"
  gotg play usa.zelda
  [ "$status" -eq 0 ]
  [[ "$output" == *"n64.usa.zelda ran with:"* ]]
}

@test "a default variant with no file of its own leaves the plain build" {
  mkdir -p "$GOTG_ENV_DIR/games/n64"
  printf '{"plain_runs": false, "default_variant": "gone"}' >"$GOTG_ENV_DIR/games/n64/usa.zelda.json"
  gotg play usa.zelda
  [ "$status" -eq 0 ]
  [[ "$output" == *"n64.usa.zelda ran with:"* ]]
}

# GTA VI plays PengVIn on an AMD card and Darner elsewhere (default_variant_by_gpu).
by_gpu() {
  mkdir -p "$GOTG_ENV_DIR/games/n64"
  : >"$GOTG_ENV_DIR/games/n64/usa.zelda.rando.nix"
  : >"$GOTG_ENV_DIR/games/n64/usa.zelda.radeon.nix"
  printf '{"plain_runs": false, "default_variant": "rando", "default_variant_by_gpu": {"amd": "radeon"}}' \
    >"$GOTG_ENV_DIR/games/n64/usa.zelda.json"
  unset GOTG_GPU_VENDOR
  export GOTG_DRM_DIR="$TEST_TMP/drm"
  mkdir -p "$GOTG_DRM_DIR/card0/device"
  echo "$1" >"$GOTG_DRM_DIR/card0/device/vendor"
}

@test "an AMD card plays the game's AMD default" {
  by_gpu 0x1002
  gotg play usa.zelda
  [ "$status" -eq 0 ]
  [[ "$output" == *"n64.usa.zelda.radeon ran with:"* ]]
  # The shim builds no spec, so install stops after it has named the build.
  : >"$NIX_LOG"
  gotg install usa.zelda
  grep -qF "build $GOTG_LIBRARY#n64.usa.zelda.radeon" "$NIX_LOG"
  gotg builds n64/usa.zelda --json
  [ "$(jq -r .default <<<"$output")" = radeon ]
}

@test "an NVIDIA card, or none the kernel names, plays the default" {
  by_gpu 0x10de
  gotg play usa.zelda
  [[ "$output" == *"n64.usa.zelda.rando ran with:"* ]]
  rm -r "$GOTG_DRM_DIR/card0"
  gotg play usa.zelda
  [[ "$output" == *"n64.usa.zelda.rando ran with:"* ]]
  GOTG_GPU_VENDOR=amd gotg play usa.zelda
  [[ "$output" == *"n64.usa.zelda.radeon ran with:"* ]]
}

@test "a named variant and a star win over the card's default" {
  by_gpu 0x1002
  gotg play usa.zelda rando
  [[ "$output" == *"n64.usa.zelda.rando ran with:"* ]]
  gotg star usa.zelda rando
  gotg play usa.zelda
  [[ "$output" == *"n64.usa.zelda.rando ran with:"* ]]
}

@test "a card default naming no variant file falls back to the default" {
  by_gpu 0x1002
  rm "$GOTG_ENV_DIR/games/n64/usa.zelda.radeon.nix"
  gotg play usa.zelda
  [[ "$output" == *"n64.usa.zelda.rando ran with:"* ]]
}

@test "a hidden build is not the card's default, and the card's default is not hidden" {
  by_gpu 0x1002
  jq '.hidden_variants = ["radeon"]' "$GOTG_ENV_DIR/games/n64/usa.zelda.json" >"$TEST_TMP/j"
  mv "$TEST_TMP/j" "$GOTG_ENV_DIR/games/n64/usa.zelda.json"
  gotg play usa.zelda
  [[ "$output" == *"n64.usa.zelda.rando ran with:"* ]]
  jq '.hidden_variants = ["rando"]' "$GOTG_ENV_DIR/games/n64/usa.zelda.json" >"$TEST_TMP/j"
  mv "$TEST_TMP/j" "$GOTG_ENV_DIR/games/n64/usa.zelda.json"
  gotg play usa.zelda
  [[ "$output" == *"n64.usa.zelda.radeon ran with:"* ]]
}

# A game with two or more builds, from its Steam entry (--ask): it asks which,
# unless the star says (docs/builds.md).
with_mod() {
  mkdir -p "$GOTG_ENV_DIR/games/n64"
  : >"$GOTG_ENV_DIR/games/n64/usa.zelda.rando.nix"
  export GOTG_UI_BIN="$TEST_TMP/bin/gotg-ui" DISPLAY=:9
  printf '#!%s\necho "chooser: $*"\n' "$(command -v bash)" >"$GOTG_UI_BIN"
  chmod +x "$GOTG_UI_BIN"
}

@test "a game with a mod, from its Steam entry, asks which in the chooser" {
  with_mod
  gotg play usa.zelda --ask
  [ "$status" -eq 0 ]
  [[ "$output" == "chooser: --choose n64/usa.zelda" ]]
  ! grep -qF "build $GOTG_LIBRARY#" "$NIX_LOG"
}

@test "gotg play naming no build never asks: the star, else the default" {
  with_mod
  gotg play usa.zelda
  [[ "$output" == *"n64.usa.zelda ran with:"* && "$output" != *chooser* ]]
  gotg star usa.zelda rando
  gotg play usa.zelda
  [[ "$output" == *"n64.usa.zelda.rando ran with:"* && "$output" != *chooser* ]]
}

@test "the star plays its build without asking, on the plain game too" {
  with_mod
  gotg star usa.zelda rando
  [ "$status" -eq 0 ]
  gotg play usa.zelda --ask
  [[ "$output" == *"n64.usa.zelda.rando ran with:"* && "$output" != *chooser* ]]
  [ "$(cat "$TEST_TMP/build.env")" = "n64/usa.zelda|rando" ]
  gotg star usa.zelda --plain
  gotg play usa.zelda --ask
  [[ "$output" == *"n64.usa.zelda ran with:"* && "$output" != *chooser* ]]
  [ "$(cat "$TEST_TMP/build.env")" = "n64/usa.zelda|" ]
}

@test "unstarring asks again" {
  with_mod
  gotg star usa.zelda rando
  gotg unstar usa.zelda
  [ "$status" -eq 0 ]
  gotg play usa.zelda --ask
  [[ "$output" == "chooser: --choose n64/usa.zelda" ]]
}

@test "--plain names the plain build, over the star and without asking" {
  with_mod
  gotg star usa.zelda rando
  gotg play usa.zelda --plain --ask
  [[ "$output" == *"n64.usa.zelda ran with:"* ]]
  gotg play usa.zelda rando --plain
  [ "$status" -ne 0 ]
}

@test "with no screen, no chooser or emulator arguments, the default is played" {
  with_mod
  printf '{"plain_runs": false, "default_variant": "rando"}' >"$GOTG_ENV_DIR/games/n64/usa.zelda.json"
  DISPLAY='' gotg play usa.zelda --ask
  [[ "$output" == *"n64.usa.zelda.rando ran with:"* ]]
  gotg play usa.zelda --ask --fullscreen
  [[ "$output" == *"n64.usa.zelda.rando ran with: --fullscreen"* ]]
  # A plain build that runs, and nothing to ask with.
  printf '{"default_variant": "rando"}' >"$GOTG_ENV_DIR/games/n64/usa.zelda.json"
  GOTG_UI_BIN="" gotg play usa.zelda --ask
  [[ "$output" == *"n64.usa.zelda ran with:"* && "$stderr" == *"no gotg-ui to ask with"* ]]
}

@test "a game with one build never asks" {
  with_mod
  printf '{"plain_runs": false}' >"$GOTG_ENV_DIR/games/n64/usa.zelda.json"
  gotg play usa.zelda --ask
  [[ "$output" == *"n64.usa.zelda.rando ran with:"* ]]
}

@test "a plain build that does not run cannot be starred" {
  with_mod
  printf '{"plain_runs": false}' >"$GOTG_ENV_DIR/games/n64/usa.zelda.json"
  gotg star usa.zelda --plain
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"plain build does not run"* ]]
  gotg star usa.zelda nope
  [ "$status" -ne 0 ]
}

@test "gotg builds says which are installed, starred, the default and running" {
  with_mod
  printf '{"default_variant": "rando", "names": {"rando": "Randomizer"}}' >"$GOTG_ENV_DIR/games/n64/usa.zelda.json"
  gotg play usa.zelda rando
  gotg star usa.zelda rando
  GOTG_GAME=n64/usa.zelda GOTG_BUILD=rando gotg builds n64/usa.zelda --json
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.current, .star]' <<<"$output")" = '["rando","rando"]' ]
  [ "$(jq -c '[.builds[] | [.variant, .label, .installed, .starred]]' <<<"$output")" = \
    '[["","emulate",false,false],["rando","Randomizer",true,true]]' ]
  [ "$(jq -r '.builds[0].needs_download_bytes' <<<"$output")" != null ]
  gotg builds n64/usa.zelda --json
  [ "$(jq -c .current <<<"$output")" = null ]
}

# GTA VI's larp owns the save set Darner plays, and is no longer played:
# hidden_variants keeps it out of every list and default, not out of `play`.
with_hidden() {
  with_mod
  : >"$GOTG_ENV_DIR/games/n64/usa.zelda.larp.nix"
  printf '{"plain_runs": false, "hidden_variants": ["larp"]}' >"$GOTG_ENV_DIR/games/n64/usa.zelda.json"
}

@test "a hidden build is not offered, defaulted or asked about" {
  with_hidden
  gotg builds n64/usa.zelda --json
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.builds[].variant]' <<<"$output")" = '["rando"]' ]
  [ "$(jq -r .default <<<"$output")" = rando ]
  # larp sorts first, so the first-mod default would have been it.
  gotg play usa.zelda --ask
  [[ "$output" == *"n64.usa.zelda.rando ran with:"* && "$output" != *chooser* ]]
  printf '{"plain_runs": false, "default_variant": "larp", "hidden_variants": ["larp"]}' \
    >"$GOTG_ENV_DIR/games/n64/usa.zelda.json"
  gotg play usa.zelda
  [[ "$output" == *"n64.usa.zelda.rando ran with:"* ]]
}

@test "a hidden build still plays when named" {
  with_hidden
  gotg play usa.zelda larp
  [ "$status" -eq 0 ]
  [[ "$output" == *"n64.usa.zelda.larp ran with:"* ]]
}

@test "the default of a game with a hidden build is still its default" {
  with_hidden
  : >"$GOTG_ENV_DIR/games/n64/usa.zelda.darner.nix"
  printf '{"plain_runs": false, "default_variant": "darner", "hidden_variants": ["larp"]}' \
    >"$GOTG_ENV_DIR/games/n64/usa.zelda.json"
  gotg play usa.zelda
  [[ "$output" == *"n64.usa.zelda.darner ran with:"* ]]
  gotg builds n64/usa.zelda --json
  [ "$(jq -c '[.default, [.builds[].variant]]' <<<"$output")" = '["darner",["darner","rando"]]' ]
}

# GTA VI's <id>.json, on the fixture game.
@test "GTA VI's builds: vodka-continued listed by name, darner and pengvin still the defaults" {
  with_hidden
  for b in darner pengvin vodka-continued; do : >"$GOTG_ENV_DIR/games/n64/usa.zelda.$b.nix"; done
  rm "$GOTG_ENV_DIR/games/n64/usa.zelda.rando.nix"
  printf '{"plain_runs": false, "default_variant": "darner", "default_variant_by_gpu": {"amd": "pengvin"}, "hidden_variants": ["larp"]}' \
    >"$GOTG_ENV_DIR/games/n64/usa.zelda.json"
  GOTG_GPU_VENDOR=nvidia gotg builds n64/usa.zelda --json
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.default, [.builds[] | [.variant, .label]]]' <<<"$output")" = \
    '["darner",[["darner","darner"],["pengvin","pengvin"],["vodka-continued","vodka-continued"]]]' ]
  GOTG_GPU_VENDOR=amd gotg builds n64/usa.zelda --json
  [ "$(jq -r .default <<<"$output")" = pengvin ]
  gotg play usa.zelda vodka-continued
  [[ "$output" == *"n64.usa.zelda.vodka-continued ran with:"* ]]
}

@test "a hidden build cannot be starred, and a star it had is passed over" {
  with_mod
  : >"$GOTG_ENV_DIR/games/n64/usa.zelda.larp.nix"
  printf '{"plain_runs": false, "default_variant": "rando"}' >"$GOTG_ENV_DIR/games/n64/usa.zelda.json"
  gotg star usa.zelda larp
  [ "$status" -eq 0 ]
  printf '{"plain_runs": false, "default_variant": "rando", "hidden_variants": ["larp"]}' \
    >"$GOTG_ENV_DIR/games/n64/usa.zelda.json"
  gotg play usa.zelda
  [[ "$output" == *"n64.usa.zelda.rando ran with:"* ]]
  gotg builds n64/usa.zelda --json
  [ "$(jq -c '[.builds[] | select(.starred)] | length' <<<"$output")" = 0 ]
  gotg star usa.zelda larp
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"larp is kept for its saves"* ]]
}

# GTA VI's PengVIn crashes NVIDIA's driver: variants_for_gpus offers a build only
# on the cards it names, and otherwise treats it as hidden -- played when named.
with_gpu_only() {
  with_mod
  : >"$GOTG_ENV_DIR/games/n64/usa.zelda.pengvin.nix"
  printf '%s' '{"plain_runs": false, "default_variant": "rando", "default_variant_by_gpu": {"amd": "pengvin"},
    "variants_for_gpus": {"pengvin": ["amd"]}}' >"$GOTG_ENV_DIR/games/n64/usa.zelda.json"
}

@test "a build for other cards is not offered or defaulted, and plays when named" {
  with_gpu_only
  export GOTG_GPU_VENDOR=nvidia
  gotg builds n64/usa.zelda --json
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.default, [.builds[].variant]]' <<<"$output")" = '["rando",["rando"]]' ]
  gotg play usa.zelda
  [[ "$output" == *"n64.usa.zelda.rando ran with:"* ]]
  gotg play usa.zelda pengvin
  [ "$status" -eq 0 ]
  [[ "$output" == *"n64.usa.zelda.pengvin ran with:"* ]]
}

@test "on a card it names, the build is offered and that card's default" {
  with_gpu_only
  export GOTG_GPU_VENDOR=amd
  gotg builds n64/usa.zelda --json
  [ "$(jq -c '[.default, [.builds[].variant]]' <<<"$output")" = '["pengvin",["pengvin","rando"]]' ]
  gotg play usa.zelda
  [[ "$output" == *"n64.usa.zelda.pengvin ran with:"* ]]
}

@test "a build for other cards cannot be starred here, and says which cards it is for" {
  with_gpu_only
  export GOTG_GPU_VENDOR=nvidia
  gotg star usa.zelda pengvin
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"pengvin is offered on amd cards only"* ]]
}

@test "a game the library's pin does not have yet updates the catalog, once, and runs" {
  export LIBRARY_LACKS=n64.usa.zelda TEST_TMP
  gotg play usa.zelda
  [ "$status" -eq 0 ]
  grep -qx "flake update catalog --flake $GOTG_LIBRARY" "$NIX_LOG"
  [[ "$output" == *"n64.usa.zelda ran with:"* ]]
}

# The lock pins the catalog by hash. Once that file has left the store, Nix
# fetches the url again, the server has moved on, and the hash is not the
# lock's: the same answer as a game the pin lacks -- move the pin, once.
@test "a catalog the server has moved past updates the pin, once, and runs" {
  export LIBRARY_STALE=1 TEST_TMP
  gotg play usa.zelda
  [ "$status" -eq 0 ]
  [ "$(grep -cx "flake update catalog --flake $GOTG_LIBRARY" "$NIX_LOG")" = 1 ]
  [[ "$output" == *"n64.usa.zelda ran with:"* ]]
}

@test "a game built from the library as it is launches from its root, with no build" {
  gotg play usa.zelda
  : >"$NIX_LOG"
  gotg play usa.zelda
  [ "$status" -eq 0 ]
  [[ "$output" == *"n64.usa.zelda ran with:"* ]]
  ! grep -q build "$NIX_LOG"
}

@test "a library that moved rebuilds a game; offline, the root it has still runs" {
  gotg play usa.zelda
  printf '{"nodes": {}}' >"$GOTG_LIBRARY/flake.lock"
  export NIX_OFFLINE=1
  gotg play usa.zelda
  [ "$status" -eq 0 ]
  [[ "$output" == *"n64.usa.zelda ran with:"* ]]
  [[ "$stderr" == *"could not rebuild"* ]]
  unset NIX_OFFLINE
  : >"$NIX_LOG"
  gotg play usa.zelda
  grep -qF "build $GOTG_LIBRARY#n64.usa.zelda" "$NIX_LOG"
}

@test "offline, a game never built cannot run, and says why" {
  export NIX_OFFLINE=1
  gotg play usa.zelda
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"$GOTG_LIBRARY"* ]]
}

@test "with no library, play says how to make one" {
  unset GOTG_LIBRARY
  fake_env env-n64
  gotg play usa.zelda
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"nix flake init -t"*"#library"* ]]
  [[ "$stderr" == *"gotg library"* ]]
  [[ "$output" != *"launched with"* ]]
}

@test "gotg library sets the library, as an absolute directory, and says it" {
  unset GOTG_LIBRARY
  mkdir -p "$TEST_TMP/mylib"
  : >"$TEST_TMP/mylib/flake.nix"
  cd "$TEST_TMP"
  gotg library mylib
  [ "$status" -eq 0 ]
  gotg library
  [ "$output" = "$TEST_TMP/mylib" ]
  # And names it gotg for Nix: the short form of everything.
  grep -qx "registry add gotg $TEST_TMP/mylib" "$NIX_LOG"
}

@test "gotg library refuses a directory with no flake in it" {
  unset GOTG_LIBRARY
  mkdir -p "$TEST_TMP/empty"
  gotg library "$TEST_TMP/empty"
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"no flake.nix"* ]]
}

@test "gotg library --help prints usage, and an option is never taken for a library" {
  unset GOTG_LIBRARY
  mkdir -p "$(dirname "$GOTG_CONFIG_FILE")"
  echo '{"library": "/kept"}' >"$GOTG_CONFIG_FILE"
  gotg library --help
  [ "$status" -eq 0 ]
  [[ "$output" == "usage: gotg library"* ]]
  gotg library --branch --help
  [ "$status" -eq 0 ]
  [[ "$output" == "usage: gotg library"* ]]
  gotg library -x
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"usage: gotg library"* && "$stderr" == *"no such option: -x"* ]]
  [ "$(jq -r .library "$GOTG_CONFIG_FILE")" = /kept ]
  run ! grep -q registry "$NIX_LOG"
}

@test "update rebuilds every game that has a root, and only those" {
  gotg play usa.zelda
  : >"$NIX_LOG"
  gotg update
  [ "$status" -eq 0 ]
  grep -qF "build $GOTG_LIBRARY#n64.usa.zelda -o $(GAMES)/n64.usa.zelda" "$NIX_LOG"
  # One game build; the client and the picker Steam starts are rebuilt too --
  # each alone here, since this nix answers no evaluation.
  [ "$(grep -c '#n64\.' "$NIX_LOG")" = 1 ]
  grep -qF "build $GOTG_LIBRARY#gotg --no-link --print-out-paths" "$NIX_LOG"
  [ "$(readlink "$GOTG_STATE_DIR/app")" = "$TEST_TMP/store/gotg" ]
  [ "$(readlink "$GOTG_STATE_DIR/picker")" = "$TEST_TMP/store/gotg-ui" ]
}

# A variant the library dropped -- Paper Mario's recut, when PaperBoat took
# its place -- left a root that failed every update after it, for good. Gone
# is not broken: it is said, with how to let it go, and the update succeeds.
@test "update says a game the library no longer has is gone, and does not fail on it" {
  printf '{}' >"$GOTG_ENV_DIR/n64.nix"
  mkdir -p "$GOTG_ENV_DIR/games/n64"
  : >"$GOTG_ENV_DIR/games/n64/usa.zelda.rando.nix"
  gotg play usa.zelda
  gotg play usa.zelda rando
  : >"$NIX_LOG"
  export LIBRARY_GONE=n64.usa.zelda.rando TEST_TMP
  gotg update
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"n64.usa.zelda.rando is no longer in the library"* ]]
  [[ "$stderr" == *"gotg clean --gone"* ]]
  [ "$(cat "$GOTG_STATE_DIR/prev/gone")" = n64.usa.zelda.rando ]
  [ -e "$(GAMES)/n64.usa.zelda.rando" ]
  grep -qF "build $GOTG_LIBRARY#n64.usa.zelda -o $(GAMES)/n64.usa.zelda" "$NIX_LOG"
}

@test "what is built here is what the games' specs name, and what roots/ still holds" {
  # saves --all, controllers --all and the GL sync walk this: with games built
  # from a library there is nothing under roots/, and walking only that was
  # every one of them finding nothing.
  load_client_libs
  local env="$TEST_TMP/store/aaaa-env-n64-usa_zelda"
  mkdir -p "$env" "$GOTG_STATE_DIR/games/n64.usa.zelda/share/gotg" \
    "$GOTG_STATE_DIR/games/n64.usa.gone/share/gotg" "$GOTG_STATE_DIR/roots/env-snes"
  jq -n --arg e "$env" '{version: 1, attr: "env-n64-usa_zelda", env: $e}' \
    >"$GOTG_STATE_DIR/games/n64.usa.zelda/share/gotg/spec.json"
  # A spec whose environment was collected is not something built here.
  jq -n '{version: 1, attr: "env-n64-usa_gone", env: "/nonexistent"}' \
    >"$GOTG_STATE_DIR/games/n64.usa.gone/share/gotg/spec.json"
  : >"$GOTG_STATE_DIR/roots/env-snes.by"
  run env_built_attrs
  [ "$status" -eq 0 ]
  [ "$output" = $'env-n64-usa_zelda\nenv-snes' ]
}


@test "a library's own apps name it as the default, and a configured one still wins" {
  # `nix run <library>#ui` runs a picker that knows where it came from; a
  # machine that has pointed gotg at a writable copy keeps using that one,
  # since a pin can only be moved there.
  unset GOTG_LIBRARY
  GOTG_LIBRARY_DEFAULT="/nix/store/aaaa-library" gotg library
  [ "$status" -eq 0 ]
  [ "$output" = "/nix/store/aaaa-library" ]
  mkdir -p "$TEST_TMP/mylib"
  : >"$TEST_TMP/mylib/flake.nix"
  gotg library "$TEST_TMP/mylib"
  GOTG_LIBRARY_DEFAULT="/nix/store/aaaa-library" gotg library
  [ "$output" = "$TEST_TMP/mylib" ]
}
