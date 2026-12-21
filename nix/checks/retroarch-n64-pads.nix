# Every control the N64 drawing names reaches that N64 input under RetroArch:
# retroarch-n64-pads.py.
{ pkgs }:
let
  inherit (pkgs) lib;
  helpers = import ../../src/client/env/machinery/helpers.nix { inherit pkgs lib; };
  n64 = import ../../src/client/env/alternatives/n64/retroarch.nix { inherit pkgs lib helpers; };
  env = pkgs.writeText "n64-retroarch.json" (builtins.toJSON n64.retroarch);
in
pkgs.runCommand "check-retroarch-n64-pads" { nativeBuildInputs = [ pkgs.python3 ]; } ''
  python3 -I ${./retroarch-n64-pads.py} ${../../config/controllers/n64.yaml} \
    ${../../src/client/lib/pads-retroarch.sh} ${pkgs.libretro.mupen64plus.src} ${env}
  touch $out
''
