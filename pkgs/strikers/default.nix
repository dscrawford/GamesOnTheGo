# Strikers, the native Super Mario Strikers port off the smstrikers decomp on
# aurora. Upstream's Linux tarball patched onto nixpkgs like pkgs/melee-pc.
# The game links only libc, libm and libz; SDL3 is inside and dlopens the
# rest by name (X11 and ALSA only in this build). The Qt settings app is left out.
{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  makeWrapper,
  zlib,
  vulkan-loader,
  libglvnd,
  libx11,
  libxext,
  libxrandr,
  libxcursor,
  libxi,
  libxfixes,
  libxscrnsaver,
  libxtst,
  alsa-lib,
  udev,
  libusb1,
}:
let
  dlopened = [
    vulkan-loader
    libglvnd
    libx11
    libxext
    libxrandr
    libxcursor
    libxi
    libxfixes
    libxscrnsaver
    libxtst
    alsa-lib
    udev
    libusb1
  ];
in
stdenv.mkDerivation (finalAttrs: {
  pname = "strikers";
  version = "2.0.0";

  src = fetchurl {
    url =
      "https://github.com/new-coke/strikers/releases/download/"
      + "v${finalAttrs.version}/strikers-linux-x86_64.tar.gz";
    hash = "sha256-vIek7N4XbUAHRa6tdIL99DRy0CeRaPoenctq1uqX480=";
  };
  sourceRoot = ".";

  nativeBuildInputs = [
    autoPatchelfHook
    makeWrapper
  ];
  buildInputs = [ zlib ] ++ dlopened;
  # Optional SDL backends: GLES 1, Steam storage, the tray icon.
  autoPatchelfIgnoreMissingDeps = [
    "libGLES_CM.so.1"
    "libGLESv1_CM.so.1"
    "libsteam_api.so"
    "libappindicator3.so.1"
    "libayatana-appindicator3.so.1"
    "libgtk-3.so.0"
    "libgdk-3.so.0"
  ];

  dontConfigure = true;
  dontBuild = true;

  # input-prompts is read from beside the executable.
  installPhase = ''
    runHook preInstall
    mkdir -p $out/share/strikers $out/bin
    cp -r strikers input-prompts licenses strikers.ini.example $out/share/strikers/
    makeWrapper $out/share/strikers/strikers $out/bin/strikers \
      --suffix LD_LIBRARY_PATH : ${lib.makeLibraryPath dlopened}
    runHook postInstall
  '';

  meta = {
    description = "Native port of Super Mario Strikers (GameCube) on the smstrikers decomp and aurora";
    homepage = "https://github.com/new-coke/strikers";
    # CC0 for the port code; the reconstructed game code in the binary cannot be licensed.
    license = lib.licenses.unfree;
    platforms = [ "x86_64-linux" ];
    mainProgram = "strikers";
  };
})
