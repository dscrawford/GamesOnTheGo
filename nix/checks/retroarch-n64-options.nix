# The N64 per-game options table and the .opt files a launch writes from it:
# retroarch-n64-options.py.
{ pkgs }:
let
  inherit (pkgs) lib;
  helpers = import ../../src/client/env/machinery/helpers.nix { inherit pkgs lib; };
  n64 = import ../../src/client/env/n64.nix { inherit pkgs lib helpers; };
  # The options the patched core takes, "auto" paks included.
  coreSrc = pkgs.applyPatches {
    name = "mupen64plus-auto-pak-src";
    inherit (pkgs.libretro.mupen64plus) src;
    patches = [ ../../src/client/env/emulators/mupen64plus-auto-pak.patch ];
  };
in
pkgs.runCommand "check-retroarch-n64-options" { nativeBuildInputs = [ pkgs.python3 ]; } ''
  python3 -I ${./retroarch-n64-options.py} \
    ${../../src/client/env/n64-retroarch-games.toml} \
    ${coreSrc}/libretro/libretro_core_options.h \
    ${n64.retroarch.gameOpts} ${n64.emulator}/bin/retroarch
  touch $out
''
