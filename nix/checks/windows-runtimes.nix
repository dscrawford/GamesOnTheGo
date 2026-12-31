# Darner's zip runtime is the exe pkgs/darner pins plus its settings as a
# .cmd; a facet a .cmd cannot express is refused (nix/windows/runtimes.nix).
{ pkgs, packages }:
let
  inherit (pkgs) lib;
  runtimes = packages.gotg-runtimes;
  darner = pkgs.callPackage ../../pkgs/darner { };
  here = "${runtimes}/xboxseries/world.grand_theft_auto_vi/darner";
  facet = pkgs.writeText "facet.json" (
    builtins.toJSON {
      title = "T";
      exe = "{emulator}/emu.exe";
      args = [ "{target}" ];
      env.SAVES = "{state}/saves";
      download = {
        name = "Emu";
        script = "Start Emu.cmd";
      };
    }
  );
  emu = pkgs.runCommand "emu" { } "mkdir $out; touch $out/emu.exe";
in
assert lib.assertMsg (
  runtimes.offered == [ "xboxseries/world.grand_theft_auto_vi.darner" ]
) "runtimes offered: ${toString runtimes.offered}";
pkgs.runCommand "check-windows-runtimes"
  {
    nativeBuildInputs = [
      pkgs.python3
      pkgs.jq
    ];
  }
  ''
    set -euo pipefail
    cmd=${lib.escapeShellArg "${here}/files/Start Darner.cmd"}
    [ "$(jq -r '[.files[].name] | join(",")' ${here}/runtime.json)" = "Start Darner.cmd,darner.exe" ]
    # The exe is the one the Linux variant runs, by its pinned hash.
    [ "$(sha256sum < ${here}/files/darner.exe | cut -d' ' -f1)" = "$(sha256sum < ${darner.src} | cut -d' ' -f1)" ]
    [ "$(jq -r '.files[] | select(.name == "darner.exe") | .sha256' ${here}/runtime.json)" \
      = "$(sha256sum < ${darner.src} | cut -d' ' -f1)" ]
    grep -qx $'set "DARNER_UPSCALER_SCALE=performance"\r' "$cmd"
    grep -qx $'set "DARNER_UPSCALER=dlss"\r' "$cmd"
    grep -qx $'"%~dp0darner.exe" "run" "%~dp0." "--execute" %\*\r' "$cmd"
    # Nothing of Proton's or the store's reaches Windows.
    if grep -Eq 'WINE|PROTON|/nix/store|DARNER_LINUX' "$cmd"; then
      echo "Linux-only settings in the start script" >&2
      exit 1
    fi
    if python3 ${../windows/runtime.py} --facet ${facet} --emulator ${emu} --out bad 2>err; then
      echo "a {state} facet was written to a .cmd" >&2
      exit 1
    fi
    grep -q '{state}' err
    touch $out
  ''
