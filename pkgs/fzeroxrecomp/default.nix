# F-Zero X: Recompiled -- n64hub's AI-written N64Recomp/RT64 static recompilation of
# F-Zero X, packaged like pkgs/mariopartytrinityrecomp. It accepts only the USA
# ROM (one GameEntry, `fzerox.n64.us.1.0`); see
# src/client/env/games/n64/usa.f_zero_x.nix. Its bundled SDL2 and libatomic give
# way to nixpkgs'.
{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  makeWrapper,
  SDL2,
  vulkan-loader,
  libGL,
  libx11,
  libxext,
  libsm,
  libice,
  libxrandr,
  libxi,
  libxcursor,
  libxfixes,
  libxkbcommon,
  wayland,
  alsa-lib,
  pipewire,
  libpulseaudio,
  udev,
  gtk3,
  freetype,
}:
stdenv.mkDerivation (finalAttrs: {
  pname = "fzeroxrecomp";
  version = "0.1.17";

  src = fetchurl {
    url =
      "https://github.com/n64hub/f-zero-x-recomp/releases/download/"
      + "v${finalAttrs.version}/FZeroXRecompiled-v${finalAttrs.version}-linux-x64.tar.gz";
    hash = "sha256-LItpMnQiIPHEG7ht6A8O061vPk07zTx42uA+WaqYkZ0=";
  };

  nativeBuildInputs = [
    autoPatchelfHook
    makeWrapper
  ];

  buildInputs = [
    SDL2
    stdenv.cc.cc.lib
    vulkan-loader
    libGL
    gtk3
    freetype
    libxkbcommon
    wayland
    alsa-lib
    pipewire
    libpulseaudio
    udev
    libx11
    libxext
    libsm
    libice
    libxrandr
    libxi
    libxcursor
    libxfixes
  ];

  installPhase = ''
    runHook preInstall
    share=$out/share/fzeroxrecomp
    mkdir -p $share
    cp -r FZeroXRecompiled assets recompcontrollerdb.txt recomplauncher.json LICENSE $share/
    chmod +x $share/FZeroXRecompiled

    # assets/ is read from the working directory; RT64 needs to be told where the Vulkan loader is.
    makeWrapper $share/FZeroXRecompiled $out/bin/FZeroXRecompiled \
      --chdir $share \
      --suffix LD_LIBRARY_PATH : ${lib.makeLibraryPath [ vulkan-loader ]}
    runHook postInstall
  '';

  meta = {
    description = "Static recompilation of F-Zero X on the N64Recomp/RT64 stack";
    homepage = "https://github.com/n64hub/f-zero-x-recomp";
    license = lib.licenses.unfree; # GPL-3.0 port code, but the binary carries recompiled game code
    platforms = [ "x86_64-linux" ];
    mainProgram = "FZeroXRecompiled";
  };
})
