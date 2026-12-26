#!/usr/bin/env bash
# sim.sh <rev-for-mp-3p> <rev-for-mp-4p>: the Deck's history, mp-3p on 12-24 then mp-4p.
set -u
root=$(mktemp -d)/envs; saves=$root/env-gamecube-usa_animal_crossing-mp; mkdir -p "$saves/acgc-mp/save/card_a"
gotg_acmp_home() { mkdir -p "$1/save"; touch "$1/settings.ini"; }
gotg_town=$saves/acgc-mp/save/card_a; gotg_port=1
launch() { # rev players
  players=$2; state=$root/env-gamecube-usa_animal_crossing-mp-${2}p; gotg_saves=$saves
  eval "$(bash /workspace/viz/364/extract.sh "$1")" 2> >(sed "s|$root/||g" >&2)
  sleep 0.01
}
id() { sed -n 's/^player_id = //p' "$1/save/mp/guest_p$2.ini"; }
launch "$1" 3
declare -A known
for n in 2 3; do # the host admits mp-3p's guests and hands each a token
  h=$(ls -d "$root"/*/coop/p$n "$saves"/acgc-mp-guests/p$n 2>/dev/null | head -1)
  echo tok >"$h/save/mp/guest_token_p$n.dat"; known[$n]=$(id "$h" $n)
done
launch "$2" 4
printf '%-7s %-55s %-10s %-6s %s\n' guest "home mp-4p uses" player_id token host
for n in 2 3 4; do
  if [ -d "$saves/acgc-mp-guests/p$n" ]; then h=$saves/acgc-mp-guests/p$n; else h=$root/env-gamecube-usa_animal_crossing-mp-4p/coop/p$n; fi
  t=no; [ -f "$h/save/mp/guest_token_p$n.dat" ] && t=yes
  p=$(id "$h" $n)
  if [ -z "${known[$n]:-}" ]; then v="admitted (new guest)"
  elif [ "$t" = yes ] && [ "$p" = "${known[$n]}" ]; then v="admitted (token verified)"
  else v="REFUSED: name already used"; fi
  printf 'Player%-1s %-55s %-10s %-6s %s\n' "$n" "${h#"$root"/}" "$p" "$t" "$v"
done
