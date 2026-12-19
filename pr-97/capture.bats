
@test "zz capture" {
  OUT="$VIZ_OUT"; mkdir -p "$OUT"
  game_host
  local gotg; gotg="$(readlink -f "$GOTG_BIN")"
  jq -r '.apps[] | select(.name == "GOTG") | .cmd' "$(sunshine_dir)/apps.json" | sed "s|$gotg|gotg|; s|$GOTG_STATE_DIR|~/.local/state/gotg|" >"$OUT/cmd.txt"
  : >"$SWAY_DIR/log"
  SUNSHINE_CLIENT_WIDTH=1920 SUNSHINE_CLIENT_HEIGHT=1080 SUNSHINE_CLIENT_FPS=60 gotg stream prep
  if gotg_has_picker=$(grep -q 'stream picker' "$OUT/cmd.txt" && echo 1); [ -n "$gotg_has_picker" ]; then
    SUNSHINE_CLIENT_WIDTH=1920 SUNSHINE_CLIENT_HEIGHT=1080 SUNSHINE_CLIENT_FPS=60 sway_run stream picker
    sed "s|$GOTG_STATE_DIR|~/.local/state/gotg|" "$TEST_TMP/gamescope.log" | head -1 >"$OUT/gamescope.txt"
  fi
  gotg stream undo
  grep -v -e 'get_outputs' "$SWAY_DIR/log" >"$OUT/sway.txt"
}
