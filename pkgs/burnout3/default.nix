# burnout3-native: Burnout 3: Takedown run natively off its decomp, upstream's
# Linux tarball patched onto nixpkgs like pkgs/safehouse. Only native_play and
# its renderer are kept: b3launcher updates itself in place and fetches mods.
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
  libxfixes,
  libxtst,
  libxscrnsaver,
  alsa-lib,
  libpulseaudio,
  pipewire,
  udev,
  dbus,
}:
let
  # dlopened by soname: Vulkan by the renderer, D-Bus by native_play, the rest by SDL3,
  # whose dlopen notes autoPatchelf also resolves.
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
  ];
in
stdenv.mkDerivation (finalAttrs: {
  pname = "burnout3-native";
  version = "1.5.2";
  rev = "927bea39";

  src = fetchurl {
    url =
      "https://github.com/u0rhs/burnout3-native/releases/download/v${finalAttrs.version}/"
      + "burnout3-native-${finalAttrs.version}-${finalAttrs.rev}-linux-x86_64.tar.gz";
    # Upstream's SHA256SUMS for v1.5.2.
    hash = "sha256-nsgm+tLcgQc+GoV8E7nLS/loSKw6kCiVFKmfm2EgL4s=";
  };

  nativeBuildInputs = [
    autoPatchelfHook
    makeWrapper
  ];
  buildInputs = [
    stdenv.cc.cc.lib
    zlib
  ]
  ++ runtimeLibs;
  # SDL3 names Steam's library and GLES 1 as optional; the renderer is Vulkan, Steam unused.
  autoPatchelfIgnoreMissingDeps = [
    "libsteam_api.so"
    "libGLES_CM.so.1"
  ];

  dontConfigure = true;
  dontBuild = true;

  # native_play finds libb3render.so and lights/ beside /proc/self/exe, so they stay together.
  installPhase = ''
    runHook preInstall
    mkdir -p $out/share/burnout3 $out/bin
    cp -r native_play libb3render.so libSDL3.so.0 lights LICENSES VERSION.txt $out/share/burnout3/
    makeWrapper $out/share/burnout3/native_play $out/bin/burnout3 \
      --suffix LD_LIBRARY_PATH : ${lib.makeLibraryPath runtimeLibs}
    runHook postInstall
  '';

  meta = {
    description = "Native PC port of Burnout 3: Takedown (US PS2 disc)";
    homepage = "https://github.com/u0rhs/burnout3-native";
    # The port's own code is MIT; the game code generated from the disc (gen/, src/libs/) is not licensed.
    license = lib.licenses.unfree;
    platforms = [ "x86_64-linux" ];
    mainProgram = "burnout3";
  };
})
