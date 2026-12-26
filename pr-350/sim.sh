#!/usr/bin/env bash
# sim.sh <rev>: what acgc-mp is built from at <rev>, and each player's music_volume in an mp-4p launch.
set -u
r=$1; g=/workspace/GamesOnTheGo
echo "\$ nix eval .#acgc-mp  (src, patches)"
nix eval --raw "$g?rev=$(git -C $g rev-parse "$r")#acgc-mp" --apply 'p: "  src:     " + (p.src.url or p.src.gitRepoUrl or "?") + (if p.src ? rev then " @ " + builtins.substring 0 8 p.src.rev else "") + "\n  patches: " + (if (p.patches or []) == [] then "(none)" else builtins.concatStringsSep ", " (map (x: builtins.unsafeDiscardStringContext (baseNameOf x)) p.patches)) + "\n"' 2>/dev/null | sed -E 's/[a-z0-9]{32}-//g'
root=$(mktemp -d); saves=$root/mp; state=$root/mp-4p; mkdir -p "$saves/acgc-mp/save"
gotg_acmp_home() { mkdir -p "$1/save"; touch "$1/settings.ini"; }
gotg_town=$saves/x; gotg_port=7777; gotg_saves=$saves; players=4
export HOOK='v=$(sed -n "s/^music_volume *= *//p" "$gotg_home/settings.ini"); echo "  player $gotg_n: music_volume = ${v:-(unset: music plays)}"'
echo "\$ mp-4p launch: settings.ini of each player"
eval "$(bash /workspace/viz/343/extract.sh "$r")"
