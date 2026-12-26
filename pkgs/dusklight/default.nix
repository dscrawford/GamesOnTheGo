# Dusklight, Twilit Realm's Twilight Princess port off the zeldaret/tp decomp,
# on aurora like melee-pc. The release AppImage, patched onto nixpkgs: the
# source build fetches Dawn, SDL3 and nod prebuilts mid-build, as Party Board's.
#
# It ships no game data: the decomp's code reads every asset from the
# player's own disc, passed as its positional argument at launch.
{
  lib,
  stdenv,
  fetchurl,
  appimageTools,
  autoPatchelfHook,
  makeWrapper,
  openssl,
  libpng,
  sqlite,
  freetype,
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
  udev,
  libusb1,
  dbus,
  pipewire,
  libdrm,
}:
let
  pname = "dusklight";
  version = "2.0.4";
  src = fetchurl {
    url =
      "https://github.com/TwilitRealm/dusklight/releases/download/"
      + "v${version}/Dusklight-v${version}-linux-x86_64.AppImage";
    hash = "sha256-Y/Z36yUUrHdjrKHVJhin6ZHZORgfVXgcfUM92VXQbP0=";
  };
  extracted = appimageTools.extract { inherit pname version src; };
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
    udev
    libusb1
    dbus
    pipewire
    libdrm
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
    openssl
    libpng
    sqlite
    freetype
    fribidi
    libthai
    stdenv.cc.cc.lib
  ]
  ++ dlopened;

  autoPatchelfIgnoreMissingDeps = [
    "libsteam_api.so"
    "libGLES_CM.so.1"
  ];

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall
    # res/, mods/ and the pipeline cache are found beside /proc/self/exe.
    mkdir -p $out/share/dusklight
    cp -r usr/bin/. $out/share/dusklight/
    rm -rf $out/share/dusklight/include $out/share/dusklight/lib
    chmod +x $out/share/dusklight/dusklight
    makeWrapper $out/share/dusklight/dusklight $out/bin/dusklight \
      --suffix LD_LIBRARY_PATH : ${lib.makeLibraryPath dlopened}
    runHook postInstall
  '';

  meta = {
    description = "Native port of Twilight Princess (GameCube) on the zeldaret/tp decomp and aurora";
    homepage = "https://github.com/TwilitRealm/dusklight";
    # The repo says CC0, but it is decompiled game code: unfree is the honest label.
    license = lib.licenses.unfree;
    platforms = [ "x86_64-linux" ];
    mainProgram = "dusklight";
  };
}
