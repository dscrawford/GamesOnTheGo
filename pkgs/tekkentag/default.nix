# The Tekken Tag Tournament PC port (adanft/TekkenTagDecomp): the decompiled
# game for x86-64, upstream's Linux tarball patched onto nixpkgs. It needs only
# libc and dlopens SDL3 itself, so the wrapper names nixpkgs' SDL3 and what it
# loads. The matchmaking server and the notice signer are left out.
{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  makeWrapper,
  sdl3,
  libglvnd,
  vulkan-loader,
  libdecor,
  alsa-lib,
  libpulseaudio,
  pipewire,
}:
let
  # dlopened by soname: SDL3 by the game, GL and Vulkan by both, audio by SDL3.
  runtimeLibs = [
    sdl3
    libglvnd
    vulkan-loader
    libdecor
    alsa-lib
    libpulseaudio
    pipewire
  ];
in
stdenv.mkDerivation (finalAttrs: {
  pname = "tekkentag";
  version = "0.2.1";

  src = fetchurl {
    url =
      "https://github.com/adanft/TekkenTagDecomp/releases/download/"
      + "v${finalAttrs.version}/ttt-v${finalAttrs.version}-linux-x86_64.tar.gz";
    hash = "sha256-AL2IZ5Elf1Y2rJFEpRHLG35lwYOW2SAiFTbuEA2Z8yM=";
  };

  nativeBuildInputs = [
    autoPatchelfHook
    makeWrapper
  ];

  dontConfigure = true;
  dontBuild = true;

  # ttt finds lang/ beside /proc/self/exe, so the real binary stays beside it.
  installPhase = ''
    runHook preInstall
    mkdir -p $out/share/tekkentag $out/bin $out/share/doc/tekkentag
    cp -r ttt ttt.syms lang LICENSES VERSION.txt $out/share/tekkentag/
    cp -r README.txt docs $out/share/doc/tekkentag/
    makeWrapper $out/share/tekkentag/ttt $out/bin/ttt \
      --set-default TTT_SDL_LIB ${lib.getLib sdl3}/lib/libSDL3.so.0 \
      --suffix LD_LIBRARY_PATH : ${lib.makeLibraryPath runtimeLibs}
    runHook postInstall
  '';

  meta = {
    description = "Native PC port of Tekken Tag Tournament (PS2), off its decompilation";
    homepage = "https://github.com/adanft/TekkenTagDecomp";
    # The port's own code is AGPL-3.0-only; the decompiled game code in the
    # same binary is not the project's to license.
    license = [
      lib.licenses.agpl3Only
      lib.licenses.unfree
    ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = [ "x86_64-linux" ];
    mainProgram = "ttt";
  };
})
