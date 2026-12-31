# Darner's Windows build: the release exe pkgs/darner fetches by hash and runs
# under Proton on Linux, here on its own.
{
  runCommand,
  callPackage,
}:
let
  darner = callPackage ../../../pkgs/darner { };
in
runCommand "darner-windows-x64-${darner.version}"
  {
    passthru = {
      inherit (darner) version;
      exe = "darner.exe";
    };
    meta.description = "Darner ${darner.version}, its Windows x64 build";
  }
  ''
    mkdir $out
    cp ${darner.src} $out/darner.exe
  ''
