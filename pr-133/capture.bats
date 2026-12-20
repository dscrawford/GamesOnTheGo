# Appended to a copy of stream-client.bats: one Deck-in-Game-Mode stream, its Moonlight line saved.
@test "viz capture" {
  export GOTG_DMI_PRODUCT_FILE="$TEST_TMP/product_name" GOTG_SYS="$TEST_TMP/sys"
  echo Galileo >"$GOTG_DMI_PRODUCT_FILE"
  mkdir -p "$GOTG_SYS/class/drm/card0-eDP-1"
  echo connected >"$GOTG_SYS/class/drm/card0-eDP-1/status"
  printf '800x1280\n' >"$GOTG_SYS/class/drm/card0-eDP-1/modes"
  unset GOTG_MACHINE
  paired_conf
  SDL_GAMECONTROLLER_IGNORE_DEVICES=0x28de/0x1205 gotg stream play desk "$GAME"
  cp "$EVENTS" "$VIZ_OUT"
}
