# TSSM Dehydrated, the native The SpongeBob SquarePants Movie port off the TSSM
# decomp (librw on OpenGL 3, SDL3 built in). Upstream's Linux tarball patched onto
# nixpkgs like pkgs/melee-pc: from source it needs upstream's patched librw, SDL
# and FFmpeg submodules on the unreleased `linux` branch, not the tagged one.
{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  makeWrapper,
  libglvnd,
  libxkbcommon,
  wayland,
  libdecor,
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
  pipewire,
  udev,
  dbus,
  libdrm,
  libgbm,
  libusb1,
  vulkan-loader,
  liburing,
  fribidi,
  libthai,
}:
let
  # SDL is static in the binary and dlopens these by soname.
  dlopened = [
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
    pipewire
    udev
    dbus
    libdrm
    libgbm
    libusb1
    vulkan-loader
    liburing
    fribidi
    libthai
  ];
in
stdenv.mkDerivation (finalAttrs: {
  pname = "tssm-dehydrated";
  version = "0.9.10";

  src = fetchurl {
    url =
      "https://github.com/aidp2/tssm-ports/releases/download/"
      + "v${finalAttrs.version}/TSSM-Dehydrated-${finalAttrs.version}-Linux-x86_64.tar.gz";
    hash = "sha256-MH25GKDdE/YqCrVUMmoiWNNtmWuhdQr6JzRCQLX8PzE=";
  };

  nativeBuildInputs = [
    autoPatchelfHook
    makeWrapper
  ];
  buildInputs = dlopened;
  # SDL's optional backends with no use here: Steam storage, OpenGL ES 1.
  autoPatchelfIgnoreMissingDeps = [
    "libsteam_api.so"
    "libGLES_CM.so.1"
  ];

  dontConfigure = true;
  dontBuild = true;

  # Not tssm-update or tssm-update-package: without that marker beside it the game
  # will not install an update (it could not replace the store anyway).
  installPhase = ''
    runHook preInstall
    mkdir -p $out/share/tssm-dehydrated $out/bin
    cp -r tssm lib licenses LEGAL-NOTICE.md THIRD-PARTY-NOTICES.txt \
      README.txt HOSTING.txt JOINING.txt LAN.txt $out/share/tssm-dehydrated/
    makeWrapper $out/share/tssm-dehydrated/tssm $out/bin/tssm \
      --suffix LD_LIBRARY_PATH : ${lib.makeLibraryPath dlopened}
    runHook postInstall
  '';

  meta = {
    description = "Native PC port of The SpongeBob SquarePants Movie (GameCube) on the TSSM decomp";
    homepage = "https://github.com/aidp2/tssm-ports";
    # Upstream says CC0 for all of it; the decompiled game code is not theirs to license.
    license = lib.licenses.unfree;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = [ "x86_64-linux" ];
    mainProgram = "tssm";
  };
})
