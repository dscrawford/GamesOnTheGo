# Nookery 1.0, the Animal Crossing port off ac-decomp (ACGC-PC-Port until 1.0),
# on aurora like melee-pc. Its AppImage is patched onto nixpkgs' libraries;
# SDL3 is linked in and dlopens its windowing and audio stack.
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
  pname = "nookery";
  version = "1.0.0";
  src = fetchurl {
    url =
      "https://github.com/flyngmt/Nookery/releases/download/"
      + "v${version}/Nookery-v${version}-linux-x86_64.AppImage";
    hash = "sha256-7z5vrIierpnTRypctlvFvgk2MoDkMJnU77gs7hfQP00=";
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
    stdenv.cc.cc.lib
  ]
  ++ dlopened;

  # The Steam overlay and the OpenGL ES 1 soname: SDL3 looks for both and
  # does without either. Rendering is Vulkan.
  autoPatchelfIgnoreMissingDeps = [
    "libsteam_api.so"
    "libGLES_CM.so.1"
  ];

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall
    mkdir -p $out/share/nookery
    # res/ and the pipeline cache are found beside /proc/self/exe.
    cp -r usr/bin/. $out/share/nookery/
    chmod +x $out/share/nookery/Nookery
    makeWrapper $out/share/nookery/Nookery $out/bin/nookery \
      --suffix LD_LIBRARY_PATH : ${lib.makeLibraryPath dlopened}
    runHook postInstall
  '';

  meta = {
    description = "Native port of Animal Crossing (GameCube) on ac-decomp and aurora";
    homepage = "https://github.com/flyngmt/Nookery";
    # Decompiled game code, not relicensable: unfree is the honest label.
    license = lib.licenses.unfree;
    platforms = [ "x86_64-linux" ];
    mainProgram = "nookery";
  };
}
