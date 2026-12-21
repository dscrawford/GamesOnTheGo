#!/usr/bin/env bash
# Starts a painter ($1) as gamescope's overlay on :7 and polls its window: map
# state and GAMESCOPE_EXTERNAL_OVERLAY, each change timestamped.
export DISPLAY=:0 GAMESCOPE_WAYLAND_DISPLAY=fake SDL_VIDEODRIVER=x11
(sleep 4 | "$1" --paint >/tmp/paint.log 2>&1) &
last=""; end=$((SECONDS+4))
while (( SECONDS < end )); do
  w=$(xwininfo -root -children 2>/dev/null | awk '/"gotg overlay"/{print $1; exit}')
  [[ -z $w ]] && continue
  s="$(xwininfo -id "$w" 2>/dev/null | awk '/Map State/{print $3}') $(xprop -id "$w" GAMESCOPE_EXTERNAL_OVERLAY 2>/dev/null)"
  [[ $s != "$last" ]] && printf '%s %s %s\n' "$(date +%T.%3N)" "$w" "$s" && last=$s
done
wait; cat /tmp/paint.log
