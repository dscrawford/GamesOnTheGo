# shellcheck over the shell client.
{ pkgs }:
let
  # Only the client, so a change elsewhere keeps this check's hash.
  src = pkgs.lib.fileset.toSource {
    root = ../../.;
    fileset = ../../src/client;
  };
in
pkgs.runCommand "check-shellcheck"
  {
    nativeBuildInputs = [ pkgs.shellcheck ];
  }
  ''
    cd ${src}
    shellcheck --external-sources --source-path=src/client src/client/bin/gotg src/client/lib/*.sh
    shellcheck -s bash src/client/play-anywhere.sh
    # Embedded into every environment's launcher by env/lib.nix.
    shellcheck -s bash src/client/env/machine.sh
    shellcheck -s bash src/client/env/proton.sh
    shellcheck -s bash src/client/env/gpu.sh
    # Every N64Recomp port runs behind it (emulators/recomp-port.nix).
    shellcheck -s bash src/client/env/emulators/recomp-quit.sh
    # Super Mario Sunshine's controls (emulators/sms-controls.nix).
    shellcheck -s bash src/client/env/emulators/sms-controls.sh
    touch $out
  ''
