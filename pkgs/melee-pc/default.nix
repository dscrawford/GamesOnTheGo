# melee-pc — the native Super Smash Bros. Melee port.
#
# Built from doldecomp/melee, which finished after six years, on top of
# aurora: a GX/OS/PAD/DVD/CARD/THP compatibility layer that renders through
# Dawn's WebGPU (Vulkan here) with SDL3 for windowing and pads. Not emulation
# and not a recompilation — the decompiled game code compiled for x86-64.
#
# Packaged from the upstream Linux tarball the same way pkgs/dk64recomp and
# pkgs/snowboardkids2recomp are: patched onto nixpkgs' libraries rather than
# rebuilt. Building it here would mean GCC specifically (the decomp relies on
# scalar_storage_order, which only GCC implements) plus aurora fetching its
# own Dawn, SDL3 and nod prebuilts mid-build — a fixed-output derivation's
# worth of network for a binary upstream already publishes.
#
# It ships no game data. The disc is the player's and is passed on the
# command line; see
# src/client/env/games/gamecube/usa.super_smash_bros_melee_rev2.nix.
#
# Still beta: upstream's own status list has VS, Classic, Adventure,
# All-Star, Training and Stadium working end to end, with online rollback
# play explicitly not implemented yet.
{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  makeWrapper,
  openssl,
  curl,
  libpng,
  sqlite,
  vulkan-loader,
  libglvnd,
  libxkbcommon,
  wayland,
  libx11,
  libxext,
  libxrandr,
  libxcursor,
  libxi,
  libxfixes,
  libxscrnsaver,
  libxtst,
  alsa-lib,
  libpulseaudio,
  udev,
  libdecor,
  libusb1,
}:
stdenv.mkDerivation (finalAttrs: {
  pname = "melee-pc";
  version = "0.4.2";

  src = fetchurl {
    url =
      "https://github.com/999sian/melee-pc/releases/download/"
      + "v${finalAttrs.version}/melee-linux-x86_64.tar.gz";
    hash = "sha256-PaOtsBK7PhWocey0nMS/G9GByEgjmwYJY2OR0e2rfXY=";
  };

  nativeBuildInputs = [
    autoPatchelfHook
    makeWrapper
  ];

  # SDL3 is upstream's own patched build, beside the binary in lib/ since
  # 0.3.1. What is named here is what the binary asks the dynamic loader for,
  # plus the stack SDL dlopens once it is running.
  buildInputs = [
    openssl
    curl
    libpng
    sqlite
    vulkan-loader
    libglvnd
    libxkbcommon
    wayland
    libdecor
    libx11
    libxext
    libxrandr
    libxcursor
    libxi
    libxfixes
    libxscrnsaver
    libxtst
    alsa-lib
    libpulseaudio
    udev
    libusb1
  ];

  # Asked for and never used here. libsteam_api is the Steam overlay, which
  # this is not launched through; libGLES_CM is the old OpenGL ES 1 soname,
  # which nothing has shipped in years; libopenxr_loader is SDL3's VR path.
  # SDL3 looks for each and does without. Rendering goes through Vulkan.
  autoPatchelfIgnoreMissingDeps = [
    "libsteam_api.so"
    "libGLES_CM.so.1"
    "libopenxr_loader.so.1"
  ];

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall
    mkdir -p $out/share/melee-pc
    cp -r melee resources initial_pipeline_cache.db melee.png melee.desktop \
      $out/share/melee-pc/
    # Upstream's SDL3, not nixpkgs': it carries their GameCube-adapter
    # patches. Their libusb is not taken; nixpkgs' is on the path below.
    mkdir -p $out/share/melee-pc/lib
    cp -P lib/libSDL3.so* $out/share/melee-pc/lib/
    chmod +x $out/share/melee-pc/melee

    # No --chdir, matching upstream's own run.sh: it resolves resources from
    # the executable's directory, so the working directory is the caller's to
    # choose. Vulkan needs the loader told where it is, which outside a NixOS
    # session it otherwise cannot find, and SDL3 dlopens its windowing and
    # audio libraries by soname at runtime rather than linking them. libusb
    # is dlopened too, since 0.2: upstream carries its own in lib/ and its
    # run.sh puts that on the path, which this does with nixpkgs' instead.
    makeWrapper $out/share/melee-pc/melee $out/bin/melee \
      --suffix LD_LIBRARY_PATH : ${
        lib.makeLibraryPath [
          vulkan-loader
          libglvnd
          libxkbcommon
          wayland
          libdecor
          libx11
          libxext
          libxrandr
          libxcursor
          libxi
          libxfixes
          libxscrnsaver
          libxtst
          alsa-lib
          libpulseaudio
          udev
          libusb1
        ]
      }
    runHook postInstall
  '';

  meta = {
    description = "Native PC port of Super Smash Bros. Melee on the doldecomp/aurora stack";
    homepage = "https://github.com/999sian/melee-pc";
    # The port code is GPL-3.0-or-later, but the decompiled game code it is
    # built from is not licensed and cannot be relicensed, so the artefact as
    # a whole is not redistributable. unfree is the honest label.
    license = lib.licenses.unfree;
    platforms = [ "x86_64-linux" ];
    mainProgram = "melee";
  };
})
