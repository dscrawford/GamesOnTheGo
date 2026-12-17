# gotg-stream-host: a cluster host's pod, around the runner in nix/wolf.nix.
{
  writeShellApplication,
  coreutils,
  curl,
  findutils,
  gotg,
  gnugrep,
  gnused,
  jq,
  nix,
  util-linux,
  stream-session,
  wolf,
}:
writeShellApplication {
  name = "gotg-stream-host";
  runtimeInputs = [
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
    LIBRARY_TEMPLATE=${../../templates/library}
  ''
  + builtins.readFile ./wolf.sh
  + builtins.readFile ./host.sh;
}
