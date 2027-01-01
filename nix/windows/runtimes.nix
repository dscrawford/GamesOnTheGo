# Each facet with a `download` as <platform>/<id>/<variant>/{runtime.json,files/}:
# what the service adds to a game's zip (src/gotg/runtimes.py, docs/windows.md).
{
  lib,
  runCommand,
  writeText,
  python3,
  envs,
  gamesDir ? ../../src/client/env/games,
}:
let
  attrFor =
    platform: id: variant:
    "env-${platform}-${lib.replaceStrings [ "." ] [ "_" ] id}-${variant}";
  # <id>.<variant>.nix: the id holds one dot, so a variant file holds two.
  variantsOf =
    platform:
    lib.concatMap (
      file:
      let
        parts = lib.splitString "." (lib.removeSuffix ".nix" file);
      in
      lib.optional (lib.hasSuffix ".nix" file && lib.length parts == 3) {
        inherit platform;
        id = "${lib.elemAt parts 0}.${lib.elemAt parts 1}";
        variant = lib.elemAt parts 2;
      }
    ) (lib.attrNames (builtins.readDir (gamesDir + "/${platform}")));
  platforms = lib.attrNames (lib.filterAttrs (_: t: t == "directory") (builtins.readDir gamesDir));
  facetOf =
    v: (envs.${attrFor v.platform v.id v.variant} or { }).gotgWindows or { supported = false; };
  offered = lib.filter (
    v:
    let
      f = facetOf v;
    in
    f.supported && f.download or null != null
  ) (lib.concatMap variantsOf platforms);
  one =
    v:
    let
      f = facetOf v;
      facet = writeText "runtime-${v.platform}-${v.id}-${v.variant}.json" (
        builtins.toJSON {
          inherit (f.manifest) exe args;
          env = f.download.env or f.manifest.env;
          download = removeAttrs f.download [ "env" ];
          title = f.manifest.title or "${v.id} (${v.variant})";
        }
      );
    in
    ''
      python3 ${./runtime.py} --facet ${facet} --emulator ${f.emulator} \
        --out "$out"/${lib.escapeShellArg "${v.platform}/${v.id}/${v.variant}"}
    '';
in
runCommand "gotg-runtimes"
  {
    nativeBuildInputs = [ python3 ];
    passthru.offered = map (v: "${v.platform}/${v.id}.${v.variant}") offered;
  }
  ''
    mkdir $out
    ${lib.concatMapStrings one offered}
  ''
