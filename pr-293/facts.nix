# What each platform launches, read from a checkout's platform files.
{ repo }:
let
  flake = builtins.getFlake "git+file:///workspace/GamesOnTheGo";
  pkgs = import flake.inputs.nixpkgs { system = "x86_64-linux"; config.allowUnfree = true; };
  lib = pkgs.lib;
  helpers = import (repo + "/src/client/env/machinery/helpers.nix") { inherit pkgs lib; };
  plats = [ "nes" "snes" "gb" "gbc" "gba" "genesis" "psx" "n64" ];
  alt = p: repo + "/src/client/env/alternatives/${p}/ares.nix";
  of = p: let e = import (repo + "/src/client/env/${p}.nix") { inherit pkgs lib helpers; gotgPkgs = { }; };
    core = lib.findFirst (a: lib.hasInfix "/lib/retroarch/cores/" (toString a)) null e.args;
  in {
    emulator = e.bin;
    core = if core == null then null else baseNameOf (toString core);
    runahead = e ? retroarch && lib.hasInfix "run_ahead_enabled" (builtins.readFile e.retroarch.cfg);
    twin = builtins.pathExists (alt p);
  };
in lib.genAttrs plats of
