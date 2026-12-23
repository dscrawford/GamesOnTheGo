{ repo }:
let
  flake = builtins.getFlake ("git+file://" + repo);
  src = flake.outPath;
  pkgs = import flake.inputs.nixpkgs { system = "x86_64-linux"; };
  lib = pkgs.lib;
  helpers = import "${src}/src/client/env/machinery/helpers.nix" { inherit pkgs lib; };
  n64 = import "${src}/src/client/env/n64.nix" { inherit pkgs lib helpers; };
in n64.retroarch.gameOpts
