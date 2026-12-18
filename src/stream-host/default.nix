# gotg-stream-host: a cluster host's pod, around the runner in nix/wolf.nix.
{
  lib,
  writeShellApplication,
  cage,
  coreutils,
  xwayland,
  curl,
  findutils,
  gotg,
  gotgRev ? "",
  gotg-stream-bridge,
  gnugrep,
  gnused,
  jq,
  mesa,
  nix,
  python3,
  util-linux,
  wlr-randr,
  xprop,
  stream-session,
  wolf,
}:
writeShellApplication {
  name = "gotg-stream-host";
  runtimeInputs = [
    (cage.override { inherit xwayland; })
    coreutils
    curl
    findutils
    gotg
    gnugrep
    gnused
    jq
    nix
    util-linux
    stream-session
  ];
  text = ''
    WOLF_DEFAULTS=${wolf.defaultConfig}
    NVRTC_LIB=${wolf.nvrtc}/lib/libnvrtc.so
    NODES_PYTHON=${python3}/bin/python3
    # Carried, not just named as the picker names it: a pixman cage takes shm
    # buffers alone, which this mesa in software draws (src/client/env/foreign-gl.nix).
    SESSION_MESA=${mesa}
    XPROP=${lib.getExe xprop}
    WLR_RANDR=${lib.getExe wlr-randr}
    NODES_SCRIPT=${./nodes.py}
    BRIDGE_BIN=${lib.getExe gotg-stream-bridge}
    LIBRARY_TEMPLATE=${../../templates/library}
    GOTG_REV=${gotgRev}
  ''
  + builtins.readFile ./wolf.sh
  + builtins.readFile ./host.sh;
}
