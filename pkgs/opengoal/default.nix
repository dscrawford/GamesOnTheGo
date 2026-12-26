# OpenGOAL: native Jak 1-3 off the jak-project decompilation, upstream's Linux
# release tarball patched onto nixpkgs like pkgs/safehouse. The self-updating
# launcher (open-goal/launcher) is not used: gk and extractor run without it.
{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  makeWrapper,
  zlib,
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
  libxxf86vm,
  libxfixes,
  libxscrnsaver,
  alsa-lib,
  libpulseaudio,
  pipewire,
  udev,
}:
let
  # dlopened by gk's statically linked SDL3: the GL and X11 ones by its ELF
  # dlopen notes (autoPatchelf), the audio and input ones only by soname.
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
    libxxf86vm
    libxfixes
    libxscrnsaver
    alsa-lib
    libpulseaudio
    pipewire
    udev
  ];
in
stdenv.mkDerivation (finalAttrs: {
  pname = "opengoal";
  version = "0.4.2";

  src = fetchurl {
    url =
      "https://github.com/open-goal/jak-project/releases/download/"
      + "v${finalAttrs.version}/opengoal-linux-v${finalAttrs.version}.tar.gz";
    hash = "sha256-9OUVJ5Wn7zDGhqV9xLSKEVKVww6Jm/7kxtM5RV9VYA4=";
  };
  sourceRoot = ".";

  nativeBuildInputs = [
    autoPatchelfHook
    makeWrapper
  ];
  buildInputs = [
    stdenv.cc.cc.lib
    zlib
  ]
  ++ runtimeLibs;
  # SDL3 asks for these if present; GLES 1 and Steam are never used by OpenGOAL.
  autoPatchelfIgnoreMissingDeps = [
    "libGLES_CM.so.1"
    "libsteam_api.so"
  ];

  dontConfigure = true;
  dontBuild = true;

  # data/ is the template a launch copies out: extractor and gk write into it.
  installPhase = ''
    runHook preInstall
    mkdir -p $out/share/opengoal $out/bin
    cp -r gk extractor goalc lib*.so.* data $out/share/opengoal/
    makeWrapper $out/share/opengoal/gk $out/bin/gk \
      --suffix LD_LIBRARY_PATH : ${lib.makeLibraryPath runtimeLibs}
    ln -s $out/share/opengoal/extractor $out/bin/extractor
    runHook postInstall
  '';

  meta = {
    description = "Native PC ports of Jak and Daxter, Jak II and Jak 3 (OpenGOAL)";
    homepage = "https://github.com/open-goal/jak-project";
    # The tools and runtime are ISC; the game itself is built from the user's disc.
    license = lib.licenses.isc;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = [ "x86_64-linux" ];
    mainProgram = "gk";
  };
})
