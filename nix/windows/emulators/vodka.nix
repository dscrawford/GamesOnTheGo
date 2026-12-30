# vodka's Windows build from the zip pkgs/vodka wraps. The runtimes it loads
# are not redistributable: scripts/get-runtimes.ps1 fetches them on the player's machine.
{
  runCommand,
  requireFile,
  unzip,
}:
let
  version = "0.9.2";
  zip = requireFile {
    name = "vodka-win64_${version}.zip";
    hash = "sha256-hmFzTXKX7PMvKVyIL4Hxk9DtWyCKoqhAYIEz1GqS+zw=";
    message = "vodka ${version}'s ZIP is substituted from https://nix-cache.dcraw.net/gotg (pkgs/vodka).";
  };
in
runCommand "vodka-windows-x64-${version}"
  {
    nativeBuildInputs = [ unzip ];
    passthru = {
      inherit version zip;
      exe = "vodka.exe";
    };
    meta.description = "vodka ${version}, its Windows x64 build";
  }
  ''
    unzip -q ${zip} -d unpacked
    mkdir $out
    cp -r unpacked/vodka.exe unpacked/vodka-launcher.exe unpacked/shader-replace \
      unpacked/scripts unpacked/licenses unpacked/LICENSE unpacked/README.md $out/
  ''
