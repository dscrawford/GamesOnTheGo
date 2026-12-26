# Torch, configured as SpaghettiKart builds it, so mk64.o2r is made from the
# player's ROM by a command. The port's own extractor sits behind two SDL
# popups ("Generate one now?", then "Found Mario Kart 64") that no pad can
# answer; pkgs/paperboat-torch is the same answer for the same problem.
#
# Pinned to the commit SpaghettiKart 1.0.0's torch submodule names. The other
# games' factories are off; N-audio stays, since Companion calls it for any
# game. FetchContent's sources are handed over as FETCHCONTENT_SOURCE_DIR_*,
# at the revisions Torch's CMakeLists pins.
{
  lib,
  stdenv,
  fetchFromGitHub,
  cmake,
  ninja,
  pkg-config,
  zlib,
}:
let
  libgfxd = fetchFromGitHub {
    owner = "glankk";
    repo = "libgfxd";
    rev = "96fd3b849f38b3a7c7b7f3ff03c5921d328e6cdf";
    hash = "sha256-dedZuV0BxU6goT+rPvrofYqTz9pTA/f6eQcsvpDWdvQ=";
  };
  yaml-cpp = fetchFromGitHub {
    owner = "jbeder";
    repo = "yaml-cpp";
    rev = "2f86d13775d119edbb69af52e5f566fd65c6953b";
    hash = "sha256-GtUTbEaRR3+GfVkt3t8EsqBHVffVKOl8urtQTaHozIo=";
  };
  spdlog = fetchFromGitHub {
    owner = "gabime";
    repo = "spdlog";
    rev = "7e635fca68d014934b4af8a1cf874f63989352b7";
    hash = "sha256-cxTaOuLXHRU8xMz9gluYz0a93O0ez2xOxbloyc1m1ns=";
  };
  tinyxml2 = fetchFromGitHub {
    owner = "leethomason";
    repo = "tinyxml2";
    rev = "10.0.0";
    hash = "sha256-9xrpPFMxkAecg3hMHzzThuy0iDt970Iqhxs57Od+g2g=";
  };
in
stdenv.mkDerivation {
  pname = "spaghettikart-torch";
  version = "0-unstable-2025-12-22";

  src = fetchFromGitHub {
    owner = "HarbourMasters";
    repo = "Torch";
    rev = "2d474ddb8da8b213fbdbb49d0273ce31fa955f35";
    hash = "sha256-zwWRU+4X9Kv+6U8CpQEOfvLeQ6wnqnh9vEu35BbGr70=";
  };

  nativeBuildInputs = [
    cmake
    ninja
    pkg-config
  ];
  buildInputs = [ zlib ];

  cmakeFlags = [
    (lib.cmakeBool "USE_STANDALONE" true)
    (lib.cmakeBool "BUILD_MK64" true)
    (lib.cmakeBool "BUILD_SM64" false)
    (lib.cmakeBool "BUILD_SF64" false)
    (lib.cmakeBool "BUILD_FZERO" false)
    (lib.cmakeBool "BUILD_MARIO_ARTIST" false)
    (lib.cmakeBool "FETCHCONTENT_FULLY_DISCONNECTED" true)
    (lib.cmakeFeature "FETCHCONTENT_SOURCE_DIR_LIBGFXD" "${libgfxd}")
    (lib.cmakeFeature "FETCHCONTENT_SOURCE_DIR_YAML-CPP" "${yaml-cpp}")
    (lib.cmakeFeature "FETCHCONTENT_SOURCE_DIR_SPDLOG" "${spdlog}")
    (lib.cmakeFeature "FETCHCONTENT_SOURCE_DIR_TINYXML2" "${tinyxml2}")
  ];

  # Torch has no install rule: the binary is the build's.
  installPhase = ''
    runHook preInstall
    install -Dm755 torch $out/bin/torch
    runHook postInstall
  '';

  meta = {
    description = "Harbour Masters' asset extractor, configured as SpaghettiKart links it";
    homepage = "https://github.com/HarbourMasters/Torch";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
    mainProgram = "torch";
  };
}
