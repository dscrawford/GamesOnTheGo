# gotg-stream-host: a cluster host's pod, around the runner in nix/wolf.nix.
{
  writeShellApplication,
  cage,
  coreutils,
  xwayland,
  curl,
  findutils,
  gotg,
  gnugrep,
  gnused,
  jq,
  nix,
  python3,
  util-linux,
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
    NODES_SCRIPT=${./nodes.py}
    LIBRARY_TEMPLATE=${../../templates/library}
  ''
  + builtins.readFile ./wolf.sh
  + builtins.readFile ./host.sh;
}
