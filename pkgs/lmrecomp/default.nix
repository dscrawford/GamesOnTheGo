# Luigi's Mansion Recompiled: the game recompiled from the player's own disc
# into a native module on first start, by the clang and ld.lld it ships, and
# run on aurora. Upstream's Linux tarball patched onto nixpkgs like
# pkgs/papercut: from source, aurora fetches Dawn and nod prebuilts mid-build.
{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  makeWrapper,
  coreutils,
  gnugrep,
  zlib,
  libpng,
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
  libusb1,
}:
let
  # SDL3 and Dawn are linked in and dlopen these by name. libcurl is left out
  # on purpose: it is only the updater's, and the store cannot take an update.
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
    libusb1
  ];
in
stdenv.mkDerivation (finalAttrs: {
  pname = "lmrecomp";
  version = "1.1.8";

  src = fetchurl {
    url =
      "https://github.com/rob646464/luigis-mansion-recompiled/releases/download/"
      + "v${finalAttrs.version}/LuigisMansionRecompiled-${finalAttrs.version}-linux-x86_64.tar.gz";
    hash = "sha256-RAuV5af1zTSYoMLp8AhotRNg2afc1sD2LpnR/D9SW0A=";
  };

  nativeBuildInputs = [
    autoPatchelfHook
    makeWrapper
  ];
  # stdenv.cc.cc.lib: libgcc_s. ld.lld's libxml2.so.2 is upstream's stub
  # beside it, found by autoPatchelf in $out.
  buildInputs = [
    zlib
    libpng
    stdenv.cc.cc.lib
  ]
  ++ dlopened;
  # SDL3's optional GLES 1 and Steam storage backends, which do without.
  autoPatchelfIgnoreMissingDeps = [
    "libGLES_CM.so.1"
    "libsteam_api.so"
  ];

  dontConfigure = true;
  dontBuild = true;

  # The program finds pipelines.bin and llvm/ beside itself, so the folder
  # stays whole. The launcher script keeps last_run.log in the data folder.
  installPhase = ''
    runHook preInstall
    mkdir -p $out/share/lmrecomp $out/bin
    cp -r . $out/share/lmrecomp/
    makeWrapper $out/share/lmrecomp/LuigisMansionRecompiled.sh $out/bin/lmrecomp \
      --prefix PATH : ${
        lib.makeBinPath [
          coreutils
          gnugrep
        ]
      } \
      --suffix LD_LIBRARY_PATH : ${lib.makeLibraryPath dlopened}
    runHook postInstall
  '';

  meta = {
    description = "Native port of Luigi's Mansion (GameCube), statically recompiled from the player's disc, on aurora";
    homepage = "https://github.com/rob646464/luigis-mansion-recompiled";
    # No licence for the port itself; lm-decomp and dusklight parts CC0,
    # aurora MIT, the bundled LLVM Apache-2.0 WITH LLVM-exception.
    license = lib.licenses.unfree;
    platforms = [ "x86_64-linux" ];
    mainProgram = "lmrecomp";
  };
})
