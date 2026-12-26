# Orpheus: the native Persona 3 FES port off p3fes-decomp, upstream's Linux zip
# patched onto nixpkgs like pkgs/burnout3. Its SDL3 and LGPL FFmpeg need only
# libc and stay beside p3pc, which finds them through $ORIGIN.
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
  libxfixes,
  libxtst,
  libxscrnsaver,
  libdrm,
  alsa-lib,
  libpulseaudio,
  pipewire,
  udev,
  dbus,
}:
let
  # dlopened by soname by SDL3, whose dlopen notes autoPatchelf also resolves.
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
    libxfixes
    libxtst
    libxscrnsaver
    libdrm
    alsa-lib
    libpulseaudio
    pipewire
    udev
    dbus
  ];
in
stdenv.mkDerivation (finalAttrs: {
  pname = "orpheus";
  version = "0.3.11";

  src = fetchurl {
    url =
      "https://github.com/Raikaru/Orpheus/releases/download/v${finalAttrs.version}/"
      + "Orpheus-v${finalAttrs.version}-linux-x64.zip";
    # Upstream's SHA256SUMS.txt for v0.3.11.
    hash = "sha256-ARcr7E1oagkogQPEm77fCNbi5e6EVNry6o/aOBS68Fo=";
  };

  nativeBuildInputs = [
    unzip
    autoPatchelfHook
    makeWrapper
  ];
  buildInputs = [ stdenv.cc.cc.lib ] ++ runtimeLibs;
  # SDL3 names Steam's library, GLES 1 and sndio as optional; none is used here.
  autoPatchelfIgnoreMissingDeps = [
    "libsteam_api.so"
    "libGLES_CM.so.1"
    "libGLESv1_CM.so.1"
    "libsndio.so.7"
  ];

  dontConfigure = true;
  dontBuild = true;

  # orpheus-mods (Aemulus/Reloaded mod tooling) is left out: GOTG passes no mods.
  installPhase = ''
    runHook preInstall
    mkdir -p $out/share/orpheus $out/bin
    cp -r p3pc libSDL3.so.0 libavcodec.so.61 libavutil.so.59 libswscale.so.8 \
      LICENSE LICENSES NOTICE THIRD_PARTY.md third_party QUICKSTART.txt VERSION.txt \
      $out/share/orpheus/
    makeWrapper $out/share/orpheus/p3pc $out/bin/p3pc \
      --suffix LD_LIBRARY_PATH : ${lib.makeLibraryPath runtimeLibs}
    runHook postInstall
  '';

  meta = {
    description = "Native PC port of Shin Megami Tensei: Persona 3 FES (USA PS2 disc)";
    homepage = "https://github.com/Raikaru/Orpheus";
    # MIT for Orpheus's own code; the code reconstructed from the retail game is not licensed.
    license = lib.licenses.unfree;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = [ "x86_64-linux" ];
    mainProgram = "p3pc";
  };
})
