# nixpkgs' Starship (Star Fox 64 on libultraship), changed in four ways: the
# source is fetched shallow (unfree, so no cache holds it); SDL2 is GOTG's game
# SDL, like the other ports; the Torch it builds to pack starship.o2r is
# installed, so the launch can extract sf64.o2r without the port's popups; and
# the wrapper, which cd'd into ~/.local/share, is gone -- the environment does that.
{
  lib,
  callPackage,
  starship-sf64,
  SDL2,
}:
let
  src = callPackage ../harbourmasters-src.nix { } {
    repo = "Starship";
    tag = "v${starship-sf64.version}";
    rev = "cb19785b51698185a688e17ba1a34c7889195bdb";
    hash = "sha256-zJTU3SEYJQtLZK/NB1BHsAEOGJ6f4A4VNn/Rzkfnfsc=";
  };
in
(starship-sf64.override {
  inherit SDL2;
  starship-sf64 = { inherit src; };
}).overrideAttrs
  (prev: {
    inherit src;
    postInstall = prev.postInstall + ''
      install -Dm755 TorchExternal/src/TorchExternal-build/torch $out/bin/torch
    '';
    postFixup = "";
  })
