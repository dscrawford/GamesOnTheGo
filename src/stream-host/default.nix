# gotg-stream-host: a cluster host's pod, around the runner in nix/wolf.nix.
{
  lib,
  writeShellApplication,
  symlinkJoin,
  coreutils,
  curl,
  egl-gbm,
  glibc,
  stdenv,
  libdrm,
  libxext,
  libx11,
  libxv,
  libxrandr,
  libxcb,
  zlib,
  wayland,
  libgbm,
  libGL,
  openssl,
  dbus,
  egl-x11,
  egl-wayland,
  findutils,
  gamescope,
  gawk,
  gotg,
  gotgRev ? "",
  gotg-stream-bridge,
  gnugrep,
  gnused,
  jq,
  mesa-demos,
  vulkan-tools,
  nix,
  python3,
  util-linux,
  stream-session,
  wolf,
  patchelf,
}:
let
  runtimeInputs = [
    coreutils
    curl
    findutils
    gamescope
    gawk
    gotg
    gnugrep
    gnused
    jq
    mesa-demos
    vulkan-tools
    nix
    util-linux
    stream-session
  ];
in
writeShellApplication {
  name = "gotg-stream-host";
  inherit runtimeInputs;
  text = ''
    # What writeShellApplication put before the pod's PATH: Wolf gets the pod's.
    RUNTIME_PATH=${lib.makeBinPath runtimeInputs}
    LDD=${glibc.bin}/bin/ldd
    PATCHELF=${lib.getExe patchelf}
    WOLF_DEFAULTS=${wolf.defaultConfig}
    NVRTC_LIB=${wolf.nvrtc}/lib/libnvrtc.so
    NODES_PYTHON=${python3}/bin/python3
    NODES_SCRIPT=${./nodes.py}
    NOTICE_PYTHON=${python3.withPackages (ps: [ ps.pygame-ce ])}/bin/python3
    NOTICE_SCRIPT=${./notice.py}
    # What the node's driver links by RUNPATH and CDI does not mount: nixpkgs'
    # nvidia-x11 libPath, last on the RUNPATH of gpu_deps' copies.
    NVIDIA_DEPS=${
      symlinkJoin {
        name = "nvidia-x11-deps";
        paths = map lib.getLib [
          libdrm
          libxext
          libx11
          libxv
          libxrandr
          libxcb
          zlib
          stdenv.cc.cc
          wayland
          libgbm
          libGL
          openssl
          dbus
        ];
      }
    }
    # NVIDIA's EGL platforms, where the node's driver package has none.
    EGL_PLATFORMS=${
      symlinkJoin {
        name = "nvidia-egl-platforms";
        paths = [
          egl-wayland
          egl-gbm
          egl-x11
        ];
      }
    }
    BRIDGE_BIN=${lib.getExe gotg-stream-bridge}
    LIBRARY_TEMPLATE=${../../templates/library}
    GOTG_REV=${gotgRev}
  ''
  + builtins.readFile ./wolf.sh
  + builtins.readFile ./host.sh;
}
