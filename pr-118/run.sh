set -e
P=$(nix build --no-link --print-out-paths --impure --expr 'with import (builtins.getFlake "nixpkgs") {}; python3.withPackages(p:[p.pygame-ce p.pyyaml])')/bin/python3
$P render.py /workspace/gotg-master chooser before.png
B=/workspace/GamesOnTheGo
$P render.py $B chooser after.png
$P render.py $B installing installing.png
for i in 1 2 3 4 5; do $P render.py $B chip-$i chip-$i.png; done
$P compose.py
