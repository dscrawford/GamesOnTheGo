# shellcheck shell=bash
# RetroArch's pads, through its SDL2 driver: SDL's GameController view, which
# danstick's mapping makes the same for every pad. One autoconfig profile per
# seated pad, by the name SDL gives it, and each player reserved to its pad.

pads_retroarch_dir() { printf '%s/config/retroarch' "$(env_state_dir "$1")"; }

# A seat's profile: SDL GameController buttons and axes (SDL_CONTROLLER_*), as
# RetroPad binds. The face buttons by position, as a SNES pad and a 360's
# own RetroArch profile have them: south is RetroPad B.
# Guide is left unbound: holding it is the overlay's, not RetroArch's menu.
GOTG_RETROARCH_PAD='input_b_btn = "0"
input_a_btn = "1"
input_y_btn = "2"
input_x_btn = "3"
input_select_btn = "4"
input_start_btn = "6"
input_l3_btn = "7"
input_r3_btn = "8"
input_l_btn = "9"
input_r_btn = "10"
input_up_btn = "11"
input_down_btn = "12"
input_left_btn = "13"
input_right_btn = "14"
input_l2_axis = "+4"
input_r2_axis = "+5"
input_l_x_plus_axis = "+0"
input_l_x_minus_axis = "-0"
input_l_y_plus_axis = "+1"
input_l_y_minus_axis = "-1"
input_r_x_plus_axis = "+2"
input_r_x_minus_axis = "-2"
input_r_y_plus_axis = "+3"
input_r_y_minus_axis = "-3"'

pads_retroarch_configure() {
  local attr="$1" dir pads published="" seating count player name file guid ids
  dir="$(pads_retroarch_dir "$attr")"
  pads="$(pads_enumerate)" || return 0
  if declare -F danstick_published >/dev/null; then
    published="$(danstick_published 2>/dev/null || true)"
  fi
  seating="$(pads_seating "$pads" "$published")"
  count="$(jq 'length' <<<"$seating")"
  # Nobody seated: keep the last bindings rather than unbinding them.
  [[ "$count" -gt 0 ]] || return 0

  mkdir -p "$dir/autoconfig/sdl2"
  # Last launch's seats, which may name a pad nobody holds now.
  rm -f "$dir/autoconfig/sdl2"/gotg-*.cfg
  : >"$dir/pads.cfg.part"
  for ((player = 1; player <= 4; player++)); do
    name=""
    # The name RetroArch's sdl2 driver sees is SDL's gamepad name, the one in
    # danstick's mapping (.seat); gotg-pads reports the joystick name, which
    # SDL renames for a mirrored clone ("Xbox 360 Controller" on a Deck).
    [[ "$player" -le "$count" ]] &&
      name="$(jq -r --argjson i "$((player - 1))" '.[$i].seat // .[$i].name' <<<"$seating")"
    printf 'input_player%d_reserved_device = "%s"\ninput_player%d_device_reservation_type = "%d"\n' \
      "$player" "$name" "$player" "$([[ -n "$name" ]] && echo 2 || echo 0)" >>"$dir/pads.cfg.part"
    [[ -n "$name" ]] || continue
    # The name is SDL's, and a file name: a slash would leave the directory.
    file="$dir/autoconfig/sdl2/gotg-${name//\//_}.cfg"
    # With the clone's vendor and product too: RetroArch scores those over the
    # name, so without them its stock profile for the mirrored pad ("X360
    # Controller") won every port on the Deck.
    guid="$(jq -r --argjson i "$((player - 1))" '.[$i].identity // ""' <<<"$seating")"
    ids=""
    [[ "$guid" =~ ^[0-9a-f]{32}$ ]] &&
      ids="$(printf 'input_vendor_id = "%d"\ninput_product_id = "%d"\n' \
        "0x${guid:10:2}${guid:8:2}" "0x${guid:18:2}${guid:16:2}")"
    printf 'input_driver = "sdl2"\ninput_device = "%s"\ninput_device_display_name = "%s"\n%s%s\n' \
      "$name" "$name" "${ids:+$ids$'\n'}" "$GOTG_RETROARCH_PAD" >"$file"
    log "player $player: $name -> RetroArch port $player"
  done
  mv "$dir/pads.cfg.part" "$dir/pads.cfg"
}
