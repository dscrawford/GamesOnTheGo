bats_require_minimum_version 1.5.0
load helper
MESA=/nix/store/0123456789abcdfghijklmnpqrsvwxyz-mesa-26.2.3
@test probe {
  setup_env; start_saves_service; write_api_config
  export GOTG_ENV_DIR="$TEST_TMP/env"; mkdir -p "$GOTG_ENV_DIR"; : >"$GOTG_ENV_DIR/n64.nix"
  fake_env env-n64
  printf '%s\n' "$MESA" >"$GOTG_ROOTS_DIR/env-n64/share/gotg/foreign-gl"
  mkdir -p "$TEST_TMP/data"; echo '{}' >"$TEST_TMP/data/overrides.json"; export GOTG_DATA="$TEST_TMP/data" GOTG_KILLSWITCH=0
  add_game n64 "usa.zelda.z64" "rom" "Zelda"; gotg refresh; stub_nix; export GOTG_FOREIGN_GL_SELF=none; use_library
  export GOTG_HOST_GL="$TEST_TMP/no-such-gl"
  {
    echo '# SteamOS: no /run/opengl-driver; env-n64 names its mesa'
    echo '$ gotg install usa.zelda        # what the picker loader runs'
    gotg install usa.zelda
    printf '%s\n' "$stderr" | grep -E "fetching the GL|installed:" | sed 's/^/  /'
    grep -q "build $MESA" "$NIX_LOG" 2>/dev/null && echo "  -> mesa fetched under the loader" || echo "  -> no mesa fetched"
    echo '$ gotg complete ready n64/usa.zelda'
    gotg complete ready n64/usa.zelda
    echo "  exit $status ${output:-}"
    [ "$status" -eq 0 ] && echo "  -> picker hands off to gotg play" || echo "  -> picker keeps its loader up"
    : >"$NIX_LOG"
    echo '$ gotg play usa.zelda           # after the picker gave up its window'
    gotg play usa.zelda
    grep -q "build $MESA" "$NIX_LOG" && echo "  -> fetching mesa, nothing on screen" || echo "  -> nothing left to fetch"
  } >"$PROBE_OUT"
  stop_saves_service
}
