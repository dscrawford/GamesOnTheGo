# MikuPan: Fatal Frame run natively off the Himuro decomp, upstream's Linux
# release zip (built by its Release workflow in Steam Runtime 3) patched onto
# nixpkgs. SDL3 and FFmpeg are linked in; only what SDL3 dlopens is added.
{
  lib,
  stdenv,
  fetchurl,
  unzip,
  autoPatchelfHook,
  makeWrapper,
  libglvnd,
  vulkan-loader,
  libxkbcommon,
  wayland,
  libdecor,
  libx11,
  libxext,
  libxrandr,
  libxcursor,
  libxi,
  libxinerama,
  libxrender,
  libxfixes,
  libxtst,
  libxscrnsaver,
  alsa-lib,
  libpulseaudio,
  pipewire,
  udev,
  dbus,
  libdrm,
  libusb1,
  fribidi,
  libthai,
}:
let
  # dlopened by soname by the static SDL3 (Vulkan for its GPU API; HID over
  # libusb; fribidi and libthai for text), all named in its dlopen notes.
  runtimeLibs = [
    libglvnd
    vulkan-loader
    libxkbcommon
    wayland
    libdecor
    libx11
    libxext
    libxrandr
    libxcursor
    libxi
    libxinerama
    libxrender
    libxfixes
    libxtst
    libxscrnsaver
    alsa-lib
    libpulseaudio
    pipewire
    udev
    dbus
    libdrm
    libusb1
    fribidi
    libthai
  ];
in
stdenv.mkDerivation (finalAttrs: {
  pname = "mikupan";
  version = "1.1.0";

  src = fetchurl {
    url =
      "https://github.com/Mikompilation/MikuPan/releases/download/v${finalAttrs.version}/"
      + "MikuPan_unified_linux_v${finalAttrs.version}.zip";
    # GitHub's digest of the release asset.
    hash = "sha256-qcDMH0NDFFU+Cy/4IyyUPeep41M9zeKjurHWiwxOYCw=";
  };
  sourceRoot = "MikuPan";

  nativeBuildInputs = [
    unzip
    autoPatchelfHook
    makeWrapper
  ];
  buildInputs = runtimeLibs;
  # SDL3's optional Steam storage, GLES 1 and JACK, none used.
  autoPatchelfIgnoreMissingDeps = [
    "libjack.so.0"
    "libsteam_api.so"
    "libGLES_CM.so.1"
  ];

  dontConfigure = true;
  dontBuild = true;

  # It finds resources/ beside /proc/self/exe; config and saves go to SDL's pref path.
  installPhase = ''
    runHook preInstall
    mkdir -p $out/share/mikupan $out/bin
    cp -r MikuPan resources $out/share/mikupan/
    makeWrapper $out/share/mikupan/MikuPan $out/bin/mikupan \
      --suffix LD_LIBRARY_PATH : ${lib.makeLibraryPath runtimeLibs}
    runHook postInstall
  '';

  meta = {
    description = "Native PC port of Fatal Frame (US) and Project Zero (PAL) off the Himuro decomp";
    homepage = "https://github.com/Mikompilation/MikuPan";
    license = lib.licenses.agpl3Only;
    platforms = [ "x86_64-linux" ];
    mainProgram = "mikupan";
  };
})
