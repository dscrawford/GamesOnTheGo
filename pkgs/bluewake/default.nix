# BlueWake, The Wind Waker statically recompiled (DolRecomp) onto RecompCore,
# a Dolphin-derived runtime for the hardware around the CPU, drawn by aurora.
# Upstream's AppImage patched onto nixpkgs like pkgs/nookery: the translated
# game module in it is made from a disc, so it cannot be built here.
{
  lib,
  stdenv,
  fetchurl,
  appimageTools,
  autoPatchelfHook,
  makeWrapper,
  llvmPackages,
  zlib,
  libpng,
  freetype,
  zstd,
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
  dbus,
}:
let
  pname = "bluewake";
  version = "0.14.0";
  src = fetchurl {
    url =
      "https://github.com/chrissotraidis/bluewake/releases/download/"
      + "v${version}/BlueWake-v${version}-linux-x86_64.AppImage";
    hash = "sha256-V5+UkjttaaSlRvR09L+e/jhhIQcbcJl+aDXW+10ZUMY=";
  };
  extracted = appimageTools.extract { inherit pname version src; };
  # SDL3 is linked in and dlopens these by name.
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
    dbus
  ];
in
stdenv.mkDerivation {
  inherit pname version;
  src = extracted;

  nativeBuildInputs = [
    autoPatchelfHook
    makeWrapper
  ];
  buildInputs = [
    llvmPackages.libcxx
    llvmPackages.libunwind
    stdenv.cc.cc.lib
    zlib
    libpng
    freetype
    zstd
  ]
  ++ dlopened;
  # The Steam storage backend (never opened: nothing calls SDL_OpenUserStorage)
  # and the OpenGL ES 1 soname; SDL3 does without either.
  autoPatchelfIgnoreMissingDeps = [
    "libsteam_api.so"
    "libGLES_CM.so.1"
  ];

  dontConfigure = true;
  dontBuild = true;

  # The host finds the module, the DSP files, the stage names and the pipeline
  # cache beside /proc/self/exe, so they stay together; usr/lib is replaced by
  # nixpkgs.
  installPhase = ''
    runHook preInstall
    mkdir -p $out/share/bluewake $out/bin
    cp -r usr/bin/. $out/share/bluewake/
    cp -r usr/share/licenses $out/share/bluewake/
    chmod +x $out/share/bluewake/bluewake
    makeWrapper $out/share/bluewake/bluewake $out/bin/bluewake \
      --suffix LD_LIBRARY_PATH : ${lib.makeLibraryPath dlopened}
    runHook postInstall
  '';

  meta = {
    description = "Static recompilation of The Legend of Zelda: The Wind Waker (GameCube, USA)";
    homepage = "https://github.com/chrissotraidis/bluewake";
    # GPL-3.0 host; the module is code translated from the game's own.
    license = lib.licenses.unfree;
    platforms = [ "x86_64-linux" ];
    mainProgram = "bluewake";
  };
}
