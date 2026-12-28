# Banjo-Tooie: Recompiled -- the N64Recomp/RT64 static recompilation of Banjo-Tooie.
#
# Upstream's prebuilt x86-64 Linux binary patched onto nixpkgs' libraries, like
# pkgs/banjorecomp. It accepts only the USA ROM (one GameEntry,
# `bt.n64.us.1.0`); see src/client/env/games/n64/usa.banjo_tooie.nix.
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
  pname = "banjotooierecomp";
  version = "1.0.2";

  src = fetchurl {
    url =
      "https://github.com/Vidanox/BanjoTooieRecompiled/releases/download/"
      + "v${finalAttrs.version}/BanjoTooieRecompiled-linux-x64.tar.gz";
    hash = "sha256-uSaoQZCzeMXnj4wZ0BaDcONIGu9HWWeaVSwTY/Vl0pg=";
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
    share=$out/share/banjotooierecomp
    mkdir -p $share
    cp -r BanjoTooieRecompiled assets COPYING $share/
    chmod +x $share/BanjoTooieRecompiled

    # assets/ is read from the working directory (upstream's run.sh cds there),
    # and RT64 dlopens the unversioned libvulkan.so, which autoPatchelf does
    # not see.
    makeWrapper $share/BanjoTooieRecompiled $out/bin/BanjoTooieRecompiled \
      --chdir $share \
      --suffix LD_LIBRARY_PATH : ${lib.makeLibraryPath [ vulkan-loader ]}
    runHook postInstall
  '';

  meta = {
    description = "Static recompilation of Banjo-Tooie on the N64Recomp/RT64 stack";
    homepage = "https://github.com/Vidanox/BanjoTooieRecompiled";
    # The port's code is GPL-3.0; the recompiled game code in the binary is not.
    license = lib.licenses.unfree; # ROM supplied by the player
    platforms = [ "x86_64-linux" ];
    mainProgram = "BanjoTooieRecompiled";
  };
})
