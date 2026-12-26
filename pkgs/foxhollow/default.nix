# Foxhollow, the native Star Fox Adventures port off zcanann/SFA-Decomp, on
# aurora like melee-pc. Built from source: upstream's Linux binary reaches
# players only through its launcher's CDN (a signed API), never a release asset.
#
# aurora FetchContents its dependencies mid-build. nixpkgs provides the ones
# its find_package accepts; the rest are pinned here and handed over as
# FETCHCONTENT_SOURCE_DIR_*. Dawn and nod are upstream's prebuilt static
# libraries, the packages aurora itself downloads by default.
#
# It ships no game data: every asset is read from the player's own disc.
{
  lib,
  clangStdenv,
  fetchFromGitHub,
  fetchzip,
  cmake,
  ninja,
  pkg-config,
  python3,
  makeWrapper,
  autoPatchelfHook,
  sdl3,
  abseil-cpp,
  xxhash,
  fmt,
  zlib,
  libpng,
  freetype,
  sqlite,
  zstd,
  libjpeg,
  curl,
  nlohmann_json,
  vulkan-loader,
  libglvnd,
  libxkbcommon,
  wayland,
  libx11,
  libdrm,
  libgbm,
}:
let
  version = "1.0.30";
  dawn = fetchzip {
    url = "https://github.com/encounter/dawn/releases/download/v20260807.225922/dawn-linux-x86_64.tar.gz";
    hash = "sha256-deRtiZ221q6PO9zejJBwa56fCM63KEh6y2p7nM+MOYU=";
    stripRoot = false;
  };
  nod = fetchzip {
    url = "https://github.com/encounter/nod/releases/download/v2.0.0-alpha.12/libnod-linux-x86_64.tar.gz";
    hash = "sha256-UepkfyagQmv2DGt4BOkl8g4xX+TxGNd0IXV93Xbmca4=";
    stripRoot = false;
  };
  imgui = fetchzip {
    url = "https://github.com/ocornut/imgui/archive/refs/tags/v1.91.9b-docking.tar.gz";
    hash = "sha256-mQOJ6jCN+7VopgZ61yzaCnt4R1QLrW7+47xxMhFRHLQ=";
  };
  tracy = fetchzip {
    url = "https://github.com/wolfpld/tracy/archive/refs/tags/v0.14.1.zip";
    hash = "sha256-vcLI9jb7eYcR162LgBQ2P4A0oiZuYRfYRQiDhlAk5TI=";
  };
  # Vulkan and GL are dlopened by Dawn, the windowing stack by SDL3.
  dlopened = [
    vulkan-loader
    libglvnd
    libxkbcommon
    wayland
    libx11
    libdrm
    libgbm
  ];
in
clangStdenv.mkDerivation {
  pname = "foxhollow";
  inherit version;

  src = fetchFromGitHub {
    owner = "JackPriceBurns";
    repo = "foxhollow";
    tag = "v${version}";
    hash = "sha256-fADvfBFS89IlQnja1vn69P2lPKxhNlhFDKDEWKAl0m0=";
  };

  nativeBuildInputs = [
    cmake
    ninja
    pkg-config
    python3
    makeWrapper
    autoPatchelfHook
  ];

  buildInputs = [
    sdl3
    abseil-cpp
    xxhash
    fmt
    zlib
    libpng
    freetype
    sqlite
    zstd
    libjpeg
    curl
    nlohmann_json
  ];

  cmakeFlags = [
    (lib.cmakeFeature "CMAKE_BUILD_TYPE" "Release")
    (lib.cmakeBool "FOXHOLLOW_DEBUG_SHORTCUTS" false)
    (lib.cmakeFeature "FOXHOLLOW_VERSION" version)
    (lib.cmakeFeature "AURORA_SDL3_PROVIDER" "system")
    (lib.cmakeFeature "AURORA_SDL3_LINKAGE" "shared")
    (lib.cmakeFeature "AURORA_DAWN_PROVIDER" "package")
    (lib.cmakeFeature "AURORA_NOD_PROVIDER" "package")
    (lib.cmakeBool "FETCHCONTENT_FULLY_DISCONNECTED" true)
    (lib.cmakeFeature "FETCHCONTENT_SOURCE_DIR_DAWN_PREBUILT" "${dawn}")
    (lib.cmakeFeature "FETCHCONTENT_SOURCE_DIR_NOD_PREBUILT" "${nod}")
    (lib.cmakeFeature "FETCHCONTENT_SOURCE_DIR_IMGUI" "${imgui}")
    (lib.cmakeFeature "FETCHCONTENT_SOURCE_DIR_TRACY" "${tracy}")
    (lib.cmakeBool "BOREALIS_BUILD_TESTS" false)
    (lib.cmakeBool "BOREALIS_ENABLE_CLI" false)
    (lib.cmakeBool "BOREALIS_ENABLE_UPDATE" false)
    (lib.cmakeBool "BOREALIS_ENABLE_SENTRY" false)
    (lib.cmakeBool "BOREALIS_ENABLE_DISCORD" false)
    (lib.cmakeBool "AURORA_ENABLE_TESTS" false)
  ];

  ninjaFlags = [ "foxhollow" ];

  installPhase = ''
    runHook preInstall
    install -Dm755 foxhollow $out/libexec/foxhollow
    makeWrapper $out/libexec/foxhollow $out/bin/foxhollow \
      --suffix LD_LIBRARY_PATH : ${lib.makeLibraryPath dlopened}
    runHook postInstall
  '';

  meta = {
    description = "Native port of Star Fox Adventures (GameCube) on SFA-Decomp and aurora";
    homepage = "https://github.com/JackPriceBurns/foxhollow";
    # The port's own code is CC0; the decompiled game code is not relicensable.
    license = lib.licenses.unfree;
    platforms = [ "x86_64-linux" ];
    mainProgram = "foxhollow";
  };
}
