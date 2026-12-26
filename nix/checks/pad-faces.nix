# Every button a controller file names reaches that console button, on every
# emulator a launch binds: pad-faces.py.
{ pkgs }:
let
  inherit (pkgs) lib;
  helpers = import ../../src/client/env/machinery/helpers.nix { inherit pkgs lib; };
  # mupen64plus-next reads its own table, not descriptors: retroarch-n64-pads.
  platforms = [
    "gb"
    "gbc"
    "gba"
    "nes"
    "snes"
    "genesis"
    "psx"
  ];
  cores = lib.genAttrs platforms (
    p:
    let
      inherit (import ../../src/client/env/${p}.nix { inherit pkgs lib helpers; }) retroarch;
    in
    {
      inherit (retroarch) remap;
      src = "${retroarch.core.src}";
    }
  );
in
pkgs.runCommand "check-pad-faces"
  {
    nativeBuildInputs = [ pkgs.python3 ];
    cores = builtins.toJSON cores;
    passAsFile = [ "cores" ];
  }
  ''
    python3 -I ${./pad-faces.py} ${../../config/controllers} ${../../tests/client/golden/pads} "$coresPath"
    touch $out
  ''
