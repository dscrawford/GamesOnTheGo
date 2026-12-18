# gotg-stream-host: a cluster host's pod, around the runner in nix/wolf.nix.
{
  lib,
  writeShellApplication,
  symlinkJoin,
  cage,
  coreutils,
  xwayland,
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
  mesa,
  mesa-demos,
  vulkan-tools,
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
    gamescope
    gawk
    gotg
    gnugrep
    gnused
    jq
    mesa-demos
    glibc.bin
    vulkan-tools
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
    NOTICE_PYTHON=${python3.withPackages (ps: [ ps.pygame-ce ])}/bin/python3
    NOTICE_SCRIPT=${./notice.py}
    # What the node's driver links by RUNPATH and CDI does not mount: nixpkgs'
    # nvidia-x11 libPath, from the image (gpu_deps links what is missing).
    NVIDIA_DEPS=${
      symlinkJoin {
        name = "nvidia-x11-deps";
        paths = [
          libdrm
          libxext
          libx11
          libxv
          libxrandr
          libxcb
          zlib
          stdenv.cc.cc.lib
          wayland
          libgbm
          libGL
          openssl
          dbus.lib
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
