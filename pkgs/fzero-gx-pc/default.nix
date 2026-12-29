# fzero-gx-pc, the native F-Zero GX port off the fzero-gx-decomp matching
# decomp on aurora. Upstream's Linux tarball patched onto nixpkgs like
# pkgs/melee-pc. SDL3 is static and dlopens the rest by name. Only the USA
# program is kept; the European and Japanese ones read other discs.
{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  makeWrapper,
  python3Minimal,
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
  dbus,
}:
let
  dlopened = [
    vulkan-loader
    libglvnd
    libxkbcommon
    wayland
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
    dbus
  ];
in
stdenv.mkDerivation (finalAttrs: {
  pname = "fzero-gx-pc";
  version = "0.1.3";

  src = fetchurl {
    url =
      "https://github.com/karamzov123/fzero-gx-pc/releases/download/"
      + "v${finalAttrs.version}/fzero-gx-pc-linux.tar.gz";
    hash = "sha256-gTiqAfNN7zRr7p6Xi8gM3pRvWFlDtTuq3vPMYjWeaN4=";
  };

  nativeBuildInputs = [
    autoPatchelfHook
    makeWrapper
  ];
  buildInputs = [ sqlite ] ++ dlopened;
  # SDL backends it can do without, each a large closure or unused here:
  # PipeWire (PulseAudio covers it), libdecor's GTK, KMS/DRM, GLES 1, Steam
  # storage, the tray icon, JACK, sndio, io_uring.
  autoPatchelfIgnoreMissingDeps = [
    "libpipewire-0.3.so.0"
    "libdecor-0.so.0"
    "libdrm.so.2"
    "libgbm.so.1"
    "libGLES_CM.so.1"
    "libGLESv1_CM.so.1"
    "libsteam_api.so"
    "libappindicator3.so.1"
    "libayatana-appindicator3.so.1"
    "libgtk-3.so.0"
    "libgdk-3.so.0"
    "libjack.so.0"
    "libsndio.so.7"
    "liburing-ffi.so.2"
  ];

  dontConfigure = true;
  dontBuild = true;

  # The first start runs tools/import_disc.py with python3, found beside the
  # real binary (SDL_GetBasePath), so the tree stays together under share/.
  installPhase = ''
    runHook preInstall
    mkdir -p $out/share/fzero-gx-pc $out/bin
    cp -r fzgx tools extern initial_pipeline_cache.db licenses LICENSE $out/share/fzero-gx-pc/
    makeWrapper $out/share/fzero-gx-pc/fzgx $out/bin/fzgx \
      --prefix PATH : ${lib.makeBinPath [ python3Minimal ]} \
      --suffix LD_LIBRARY_PATH : ${lib.makeLibraryPath dlopened}
    runHook postInstall
  '';

  meta = {
    description = "Native port of F-Zero GX (GameCube) on the fzero-gx-decomp decomp and aurora";
    homepage = "https://github.com/karamzov123/fzero-gx-pc";
    # CC0 for the port code; the reconstructed game code in the binary cannot be licensed.
    license = lib.licenses.unfree;
    platforms = [ "x86_64-linux" ];
    mainProgram = "fzgx";
  };
})
