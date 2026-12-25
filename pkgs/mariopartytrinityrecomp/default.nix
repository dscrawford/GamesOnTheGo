# Mario Party Trinity: Recompiled -- Mario Party 1, 2 and 3 as one game, on
# the N64Recomp/RT64 stack. Packaged like pkgs/snowboardkids2recomp: the
# upstream Linux build patched onto nixpkgs' libraries.
#
# Upstream bundles its own SDL2 and libatomic; both are dropped for nixpkgs'
# so the pads go through the same SDL every other port here uses.
# The three ROMs are the player's: src/client/env/games/n64/usa.mario_party_trinity.nix.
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
