# Paper Cut, the native Paper Mario: The Thousand-Year Door port off the TTYD
# decomp on aurora. Upstream's Linux tarball patched onto nixpkgs like
# pkgs/melee-pc: from source, aurora fetches Dawn and SDL3 prebuilts mid-build.
# The binaries link only libc, libm and libz; the rest is dlopened, by name.
{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  makeWrapper,
  zlib,
  fribidi,
  libthai,
  vulkan-loader,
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
}:
let
  dlopened = [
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
    pipewire
    udev
    dbus
    libdrm
  ];
in
stdenv.mkDerivation (finalAttrs: {
  pname = "papercut";
  version = "0.7.1";

  src = fetchurl {
    url =
      "https://github.com/LLCOOLT/paper-cut/releases/download/"
      + "v${finalAttrs.version}/papercut-${finalAttrs.version}-linux-x64.tar.xz";
    hash = "sha256-fa1U2sABfgvaBc7l0kX32sFM63Jqctqj9mxjzLxsO8U=";
  };
  sourceRoot = ".";

  nativeBuildInputs = [
    autoPatchelfHook
    makeWrapper
  ];
  buildInputs = [
    zlib
    fribidi
    libthai
  ]
  ++ dlopened;
  # Optional backends SDL and Steam integration try and do without.
  autoPatchelfIgnoreMissingDeps = [
    "libGLES_CM.so.1"
    "libGLESv1_CM.so.1"
    "libjack.so.0"
    "libsndio.so.7"
    "libsteam_api.so"
    "liburing-ffi.so.2"
  ];

  dontConfigure = true;
  dontBuild = true;

  # ttyd-us is the launcher too: it reads the disc's region and execs the
  # ttyd-jp or ttyd-eu beside it, so the three stay together.
  installPhase = ''
    runHook preInstall
    mkdir -p $out/share/papercut $out/bin
    cp -r ttyd-us ttyd-jp ttyd-eu initial_pipeline_cache.db LICENSE.txt THIRD_PARTY.txt \
      $out/share/papercut/
    makeWrapper $out/share/papercut/ttyd-us $out/bin/papercut \
      --suffix LD_LIBRARY_PATH : ${lib.makeLibraryPath dlopened}
    runHook postInstall
  '';

  meta = {
    description = "Native port of Paper Mario: The Thousand-Year Door (GameCube) on the TTYD decomp and aurora";
    homepage = "https://github.com/LLCOOLT/paper-cut";
    # MIT for the port; the decompiled game code in the binary cannot be licensed.
    license = lib.licenses.unfree;
    platforms = [ "x86_64-linux" ];
    mainProgram = "papercut";
  };
})
