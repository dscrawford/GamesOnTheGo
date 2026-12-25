# Mario Party Trinity: Recompiled: MP1, MP2 and MP3 as one game, packaged like
# pkgs/snowboardkids2recomp. Its bundled SDL2 and libatomic give way to nixpkgs'.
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
  pname = "mariopartytrinityrecomp";
  version = "0.2.0";

  src = fetchurl {
    url =
      "https://github.com/n64hub/mario-party-trinity-recomp/releases/download/"
      + "v${finalAttrs.version}/MarioPartyTrinityRecompiled-v${finalAttrs.version}-linux-x64.tar.gz";
    hash = "sha256-9vOS7klCgiCGRUjIZ/+0B91Z/KFU/OE79eUNOnqof30=";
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
    share=$out/share/mariopartytrinityrecomp
    mkdir -p $share
    cp -r MarioPartyTrinityRecompiled assets recompcontrollerdb.txt recomplauncher.json $share/
    chmod +x $share/MarioPartyTrinityRecompiled

    # assets/ is read from the working directory; RT64 needs to be told where the Vulkan loader is.
    makeWrapper $share/MarioPartyTrinityRecompiled $out/bin/MarioPartyTrinityRecompiled \
      --chdir $share \
      --suffix LD_LIBRARY_PATH : ${lib.makeLibraryPath [ vulkan-loader ]}
    runHook postInstall
  '';

  meta = {
    description = "Static recompilation of Mario Party 1, 2 and 3 played as one game";
    homepage = "https://github.com/n64hub/mario-party-trinity-recomp";
    license = lib.licenses.gpl3Only; # the ROMs are supplied by the player
    platforms = [ "x86_64-linux" ];
    mainProgram = "MarioPartyTrinityRecompiled";
  };
})
