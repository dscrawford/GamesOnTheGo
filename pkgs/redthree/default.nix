# Red Three, TypingTurtle's static recompilation of Rogue Squadron III: Rebel
# Strike (a fork of Red Two), on aurora like Dusklight. The release AppImage,
# patched onto nixpkgs: a source build translates the player's own disc into
# C++ at build time, which a Nix build cannot have.
#
# It ships the game's code in recompiled form and none of its data: every
# asset is read from the player's disc, given with --disc at launch.
{
  lib,
  stdenv,
  fetchurl,
  appimageTools,
  autoPatchelfHook,
  makeWrapper,
  libpng,
  zlib,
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
  pipewire,
  udev,
  dbus,
  libdrm,
}:
let
  pname = "redthree";
  version = "0.3.2";
  src = fetchurl {
    url = "https://github.com/TypingTurtle/red_three/releases/download/v${version}/RedThree-x86_64.AppImage";
    hash = "sha256-dSf9em3KpDTA4jHHGfHAFcM1J8Nc7Dm++bOM+Yd0AH8=";
  };
  extracted = appimageTools.extract { inherit pname version src; };
  # Upstream's own card formatter (its Dolphin import uses it), for blankCard.
  cardSrc = name: hash: fetchurl {
    url = "https://raw.githubusercontent.com/TypingTurtle/red_three/v${version}/src/runtime/${name}";
    inherit hash;
  };
  cardCpp = cardSrc "card_image.cpp" "sha256-O6OUb1WTp4wiIjqT1EiGE67gsM8wFe26vIreq9XpL54=";
  cardH = cardSrc "card_image.h" "sha256-uYsCkgFUyPx6SGqIB5PoGqqLkC6cz9P3P+9PPhPBJUc=";
  # SDL and Dawn dlopen these. libcurl is left out on purpose: it is the
  # update check's and RetroAchievements' only way onto the network.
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
    pipewire
    udev
    dbus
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
    libpng
    zlib
    freetype
    stdenv.cc.cc.lib
  ]
  ++ dlopened;

  autoPatchelfIgnoreMissingDeps = [
    "libsteam_api.so"
    "libGLES_CM.so.1"
  ];

  dontConfigure = true;

  # A formatted, empty Memory Card 59. Red Three creates a new card unformatted
  # and the game then stops at "corrupted data, needs to be formatted".
  buildPhase = ''
    runHook preBuild
    mkdir card && cp ${cardCpp} card/card_image.cpp && cp ${cardH} card/card_image.h
    cat >card/main.cpp <<'EOF'
    #include "card_image.h"
    #include <cstdio>
    int main(int, char** argv) {
        std::vector<uint8_t> img(512 * 1024);
        // 2026-01-01 in timebase ticks since 2000: fixed, so the build repeats.
        rt::card::format(img, 820454400ull * 40500000ull);
        if (!rt::card::isFormatted(img)) return 1;
        FILE* f = fopen(argv[1], "wb");
        return f && fwrite(img.data(), 1, img.size(), f) == img.size() && fclose(f) == 0 ? 0 : 1;
    }
    EOF
    $CXX -std=c++17 -O1 -o card/format card/main.cpp card/card_image.cpp
    card/format blank-card.raw
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    # The pipeline cache sits beside the binary and the font in ../share/red-two.
    mkdir -p $out/share/redthree
    cp -r usr/bin usr/share $out/share/redthree/
    chmod +x $out/share/redthree/bin/red_three
    install -Dm444 blank-card.raw $out/share/redthree/blank-card.raw
    makeWrapper $out/share/redthree/bin/red_three $out/bin/red_three \
      --suffix LD_LIBRARY_PATH : ${lib.makeLibraryPath dlopened}
    runHook postInstall
  '';

  meta = {
    description = "Native static recompilation of Star Wars Rogue Squadron III: Rebel Strike (GameCube, USA)";
    homepage = "https://github.com/TypingTurtle/red_three";
    # MIT for the recompiler and runtime; the binary holds the game's code, recompiled.
    license = lib.licenses.unfree;
    platforms = [ "x86_64-linux" ];
    mainProgram = "red_three";
  };
}
