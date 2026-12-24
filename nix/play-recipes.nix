# GOTG_PLAY_RECIPES_DIR: the mods a phone can play that are made from catalog
# ROMs at launch (Smash Remix, the Mario Party combos), as each variant's own
# preLaunch, so the pod holding the ROMs makes what the launcher makes.
#
#   <platform>/<id>.<variant>        the recipe: `<it> <state> <target>`, the
#                                    other games it needs in $GOTG_GAME_*
#   <platform>/<id>.<variant>.json   {out, requires}: the ROM it leaves in
#                                    <state>, and those games
#
# Left out: a variant on a native port (no ROM to hand a browser), a variant
# with no recipe, and the ones env/roms (built whole) or env/patches (patched
# in the tab) already serve.
{
  pkgs,
  lib ? pkgs.lib,
  tools,
}:

let
  env = ../src/client/env;
  systems = (lib.importJSON ../src/gotg/service/play_systems.json).browser;
  helpers = import (env + "/machinery/helpers.nix") { inherit pkgs lib; };
  gotgPkgs = tools // {
    danstick-rs = null;
    gotg-pads = null;
  };
  args = {
    inherit
      pkgs
      lib
      helpers
      gotgPkgs
      ;
  };
  served =
    sub: platform: name:
    builtins.pathExists (env + "/${sub}/${platform}/${name}.nix");

  entries = lib.concatMap (
    platform:
    let
      dir = env + "/games/${platform}";
      base = import (env + "/${platform}.nix") args;
      names = map (lib.removeSuffix ".nix") (
        lib.filter (n: lib.hasSuffix ".nix" n) (lib.attrNames (builtins.readDir dir))
      );
      variants = lib.filter (n: lib.length (lib.splitString "." n) == 3) names;
      entry =
        name:
        let
          id = lib.concatStringsSep "." (lib.take 2 (lib.splitString "." name));
          plainFile = dir + "/${id}.nix";
          own = import (dir + "/${name}.nix") (args // { inherit base; });
          plain =
            if !(own.onPlatform or false) && builtins.pathExists plainFile then
              import plainFile (args // { inherit base; })
            else
              { };
          effective = plain // own;
          port = effective ? emulator || (effective.nativePort or false);
          # The ROM the emulator is handed: the one argument under {state}
          # with one of the platform's extensions.
          outs = lib.filter (
            a:
            lib.isString a
            && lib.hasPrefix "{state}/" a
            && lib.any (e: lib.hasSuffix e a) systems.${platform}.exts
          ) (effective.args or [ ]);
        in
        lib.optional
          (
            !port
            && own ? preLaunch
            && outs != [ ]
            && !(served "roms" platform name)
            && !(served "patches" platform name)
          )
          {
            inherit platform name;
            out = lib.removePrefix "{state}/" (lib.head outs);
            requires = map (r: r.game) (own.requires or [ ]);
            script = pkgs.writeShellApplication {
              name = "gotg-play-${name}";
              runtimeInputs = (own.path or [ ]) ++ [
                pkgs.coreutils
                pkgs.findutils
              ];
              text = ''
                state="$1"
                target="$2"
                ${own.preLaunch}
              '';
            };
          };
    in
    lib.concatMap entry variants
  ) (lib.filter (p: builtins.pathExists (env + "/games/${p}")) (lib.attrNames systems));
in
pkgs.runCommand "gotg-play-recipes" { passthru = { inherit entries; }; } (
  "mkdir -p $out\n"
  + lib.concatMapStrings (e: ''
    install -Dm555 ${e.script}/bin/gotg-play-${e.name} $out/${e.platform}/${e.name}
    install -Dm444 ${
      pkgs.writeText "${e.name}.json" (builtins.toJSON { inherit (e) out requires; })
    } $out/${e.platform}/${e.name}.json
  '') entries
)
