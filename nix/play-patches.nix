# The browser player's patches (GOTG_PLAY_PATCHES_DIR): each
# src/client/env/patches/<platform>/<id>.<variant>.nix, copied to
# <platform>/<id>.<variant>.ups. Copied, not linked: the service opens them
# with O_NOFOLLOW (routes_play.py).
{
  lib,
  callPackage,
  runCommand,
}:

let
  root = ../src/client/env/patches;
  dirs = lib.attrNames (lib.filterAttrs (_: kind: kind == "directory") (builtins.readDir root));
  entries = lib.concatMap (
    platform:
    map (file: {
      inherit platform;
      name = lib.removeSuffix ".nix" file;
      patch = callPackage (root + "/${platform}/${file}") { };
    }) (lib.filter (lib.hasSuffix ".nix") (lib.attrNames (builtins.readDir (root + "/${platform}"))))
  ) dirs;
in
runCommand "gotg-play-patches" { } (
  lib.concatMapStrings (e: ''
    install -Dm444 ${e.patch} $out/${e.platform}/${e.name}.ups
  '') entries
)
