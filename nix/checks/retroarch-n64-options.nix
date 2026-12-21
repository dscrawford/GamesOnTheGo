# The N64 per-game options table and the .opt files a launch writes from it:
# retroarch-n64-options.py.
{ pkgs }:
let
  inherit (pkgs) lib;
  helpers = import ../../src/client/env/machinery/helpers.nix { inherit pkgs lib; };
  n64 = import ../../src/client/env/n64.nix { inherit pkgs lib helpers; };
in
pkgs.runCommand "check-retroarch-n64-options" { nativeBuildInputs = [ pkgs.python3 ]; } ''
  python3 -I ${./retroarch-n64-options.py} \
    ${../../src/client/env/n64-retroarch-games.toml} \
    ${pkgs.libretro.mupen64plus.src}/libretro/libretro_core_options.h \
    ${n64.retroarch.gameOpts} ${n64.emulator}/bin/retroarch
  touch $out
''
