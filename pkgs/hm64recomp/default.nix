# Harvest Moon 64: Recompiled, packaged like pkgs/dk64recomp: upstream's Linux
# binary patched onto nixpkgs' libraries, a tarball inside the release zip.
{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  makeWrapper,
  unzip,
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
  # gtk3 is the ROM chooser (never opened: the launch hands the ROM over),
  # curl the Thunderstore mod browser, freetype the menus.
  gtk3,
  curl,
  freetype,
}:
stdenv.mkDerivation (finalAttrs: {
  pname = "hm64recomp";
  version = "1.2.3";

  src = fetchurl {
    url =
      "https://github.com/HarvestMoon64Recomp/HarvestMoon64Recomp/releases/download/"
      + "v${finalAttrs.version}/HarvestMoon64Recompiled-v${finalAttrs.version}-Linux-X64.zip";
    hash = "sha256-5XI19tI14k/e7s9zPUR2ZWcU3svcwVg8ePLNtW8VkCo=";
  };

  nativeBuildInputs = [
    autoPatchelfHook
    makeWrapper
    unzip
  ];

  buildInputs = [
    SDL2
    stdenv.cc.cc.lib
    vulkan-loader
    libGL
    gtk3
    curl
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

  unpackPhase = ''
    runHook preUnpack
    unzip -q $src
    mkdir src
    tar xzf HarvestMoon64Recompiled.tar.gz -C src
    cd src
    runHook postUnpack
  '';

  installPhase = ''
    runHook preInstall
    share=$out/share/hm64recomp
    mkdir -p $share
    cp -r HarvestMoon64Recompiled assets recompcontrollerdb.txt $share/
    chmod +x $share/HarvestMoon64Recompiled

    # assets/ is read from the working directory, and RT64 dlopens the
    # unversioned libvulkan.so, which autoPatchelf does not see.
    makeWrapper $share/HarvestMoon64Recompiled $out/bin/HarvestMoon64Recompiled \
      --chdir $share \
      --suffix LD_LIBRARY_PATH : ${lib.makeLibraryPath [ vulkan-loader ]}
    runHook postInstall
  '';

  meta = {
    description = "Static recompilation of Harvest Moon 64 on the N64Recomp/RT64 stack";
    homepage = "https://github.com/HarvestMoon64Recomp/HarvestMoon64Recomp";
    license = lib.licenses.unfree; # recompiled game code; ROM supplied by the player
    platforms = [ "x86_64-linux" ];
    mainProgram = "HarvestMoon64Recompiled";
  };
})
