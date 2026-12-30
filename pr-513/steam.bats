bats_require_minimum_version 1.5.0
load "$HELPER"
setup() { setup_env; start_saves_service; write_api_config; add_game xboxseries world.grand_theft_auto_vi.iso "iso" "Grand Theft Auto VI"; add_game gamecube usa.super_mario_sunshine.rvz "iso" "Super Mario Sunshine"; export GOTG_STEAM_HELPER="$(dirname "$GOTG_BIN")/../share/gotg/steam/shortcuts.py"; }
teardown() { stop_saves_service; }
@test scenario {
  for g in xboxseries/world.grand_theft_auto_vi.iso gamecube/usa.super_mario_sunshine.rvz; do mkdir -p "$GOTG_GAMES_DIR/${g%/*}"; printf x >"$GOTG_GAMES_DIR/$g"; done
  for r in xboxseries.world.grand_theft_auto_vi.vodka gamecube.usa.super_mario_sunshine gamecube.usa.super_mario_sunshine.bse; do mkdir -p "$GOTG_STATE_DIR/games/$r/bin"; done
  run "$GOTG_BIN" steam sync
  { echo '$ ls ~/.local/state/gotg/games'; ls "$GOTG_STATE_DIR/games"; echo; echo '$ gotg steam sync'; echo "$output" | grep -v 'artwork\|^$\|Restart'; echo; echo '$ gotg steam list'; python3 "$GOTG_STEAM_HELPER" --file "$GOTG_STEAM_SHORTCUTS" list | jq -r '.[] | "\(.name)\n  \(.exe | sub(".*/Games/"; "~/Games/"))"'; echo; echo '$ grep ^exec ~/Games/xboxseries/play-world.grand_theft_auto_vi.sh'; f="$GOTG_GAMES_DIR/xboxseries/play-world.grand_theft_auto_vi.sh"; if [ -e "$f" ]; then grep -h '^exec "$GOTG"' "$f" | sed 's/^exec "$GOTG" //'; else echo '(no such file: no entry for the game)'; fi; } > "$OUT"
}
