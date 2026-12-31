# A game's library output as one exe that plays on Windows without Nix:
# `nix build <library>#<output>.gotgWindows`, pushed by `gotg port push
# --windows` and downloaded from the web app. See docs/windows.md.
#
# $out/gotg-<output>.exe is gotg.exe with the game's spec after it (the spec,
# its length as a little-endian u64, GOTGSPEC; home.rs). $out/tools/<id>.zip
# are the tools the spec names, the emulator first: pushed once each and
# shared by every game, so a game's exe is a few MiB. Like a .run, no game data.
{
  lib,
  runCommand,
  writeText,
  jq,
  python3,
  zip,
}:
{
  # platform.id[.variant], as the library names the output.
  name,
  # The library spec (lib/library.nix `fields`).
  fields,
  # The environment's passthru.gotgWindows.
  facet,
  # The launcher: a package with bin/gotg.exe (rust/gotg-launch.nix).
  launcher,
}:
if !facet.supported then
  throw "${name}: no Windows build: ${facet.reason}"
else if launcher == null then
  throw "${name}: no Windows launcher in this flake yet (rust/gotg-launch.nix)"
else
  let
    toolZip = tool: dir: runCommand "gotg-tool-${tool}.zip" { nativeBuildInputs = [ zip ]; } ''
      cp -r --no-preserve=mode ${dir} t
      cd t
      # Reproducible: one mtime (zip's floor is 1980), sorted entries, no
      # extra attributes. The same build is the same bytes, so the same id.
      find . -exec touch -h -d @315532800 {} +
      find . -mindepth 1 -printf '%P\n' | LC_ALL=C sort | zip -X -q -D -@ "$out"
    '';
    zips = lib.mapAttrs toolZip facet.zips;
    spec = writeText "gotg-spec-${name}-windows.json" (
      builtins.toJSON (removeAttrs fields [ "env" ] // { output = name; windows = facet.manifest; })
    );
    zipArgs = lib.concatStrings (lib.mapAttrsToList (n: z: " --zip ${lib.escapeShellArg n} ${z}") zips);
    fileArgs = lib.concatStrings (lib.mapAttrsToList (rel: src: " --file ${lib.escapeShellArg rel} ${src}") facet.files);
    exe = lib.removePrefix "{emulator}/" facet.manifest.exe;
  in
  runCommand "gotg-${name}-windows"
    {
      nativeBuildInputs = [ jq python3 ];
      passthru = { inherit spec facet zips; };
      meta.description = "${name}, as one exe that plays on Windows";
    }
    ''
      ${lib.optionalString (lib.hasPrefix "{emulator}/" facet.manifest.exe) ''
        [ -f ${lib.escapeShellArg "${facet.emulator}/${exe}"} ] || {
          echo "bundle: ${exe} is not in the emulator's Windows build" >&2
          exit 1
        }
      ''}
      mkdir -p $out/tools
      python3 ${./seal.py} --launcher ${launcher}/bin/gotg.exe --spec ${spec} \
        --out $out/gotg-${name}.exe --tools $out/tools${zipArgs}${fileArgs}
    ''
