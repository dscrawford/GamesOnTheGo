# GOTG_PLAY_ROMS_DIR: env/roms/<platform>/<id>.<variant>.nix, the variants Nix builds
# whole, as <platform>/<id>.<variant>.zip holding <id>.<variant><the platform's first extension>.
# Zipped as the catalog's ROMs are: Rogue is 32 MiB bare, half that zipped.
{
  lib,
  callPackage,
  runCommand,
  zip,
}:

let
  root = ../src/client/env/roms;
  systems = (lib.importJSON ../src/gotg/service/play_systems.json).browser;
  dirs = lib.attrNames (lib.filterAttrs (_: kind: kind == "directory") (builtins.readDir root));
  entries = lib.concatMap (
    platform:
    map (file: {
      inherit platform;
      name = lib.removeSuffix ".nix" file;
      ext = lib.head systems.${platform}.exts;
      rom = callPackage (root + "/${platform}/${file}") { };
    }) (lib.filter (lib.hasSuffix ".nix") (lib.attrNames (builtins.readDir (root + "/${platform}"))))
  ) dirs;
in
runCommand "gotg-play-roms" { nativeBuildInputs = [ zip ]; } (
  lib.concatMapStrings (e: ''
    mkdir -p $out/${e.platform} work
    ln -sf ${e.rom} work/${e.name}${e.ext}
    # -X and the store's fixed mtime keep the zip byte-for-byte reproducible.
    (cd work && zip -9 -X -q $out/${e.platform}/${e.name}.zip ${e.name}${e.ext})
    chmod 444 $out/${e.platform}/${e.name}.zip
  '') entries
)
