# The native Pokémon Colosseum port Orre Launcher builds on the player's PC,
# built here from the same pins (its src/game-release.json at v0.7.1): the
# port, the pkmn-colosseum decomp, and the Vulkan backend's tarballs. No game
# data goes in; the disc is read when the game runs. The launcher itself is
# left out: it updates itself and the game, and talks to its online server.
{
  lib,
  stdenv,
  fetchgit,
  fetchFromGitHub,
  fetchurl,
  linkFarm,
  llvmPackages_21,
  cmake,
  ninja,
  python3,
  rsync,
  patch,
  git,
  SDL2,
  libglvnd,
  vulkan-loader,
  libusb1,
}:
let
  clang = llvmPackages_21.clang-unwrapped;
  decomp = fetchFromGitHub {
    owner = "chasem-dev";
    repo = "pkmn-colosseum";
    rev = "c2684d5dfc059603c7cb4c0063a9c383b5de8111";
    hash = "sha256-2BvzmukFMfHLkOAF0ChBX/wD8PUeijMdEIfaOnfgpmA=";
  };
  # What sms_gx's CMake would download at configure time (its SMS_GX_VULKAN_DEPS).
  vulkanDeps = linkFarm "colo-port-vulkan-deps" {
    "vulkan-headers-1.3.296.tar.gz" = fetchurl {
      url = "https://github.com/KhronosGroup/Vulkan-Headers/archive/refs/tags/v1.3.296.tar.gz";
      hash = "sha256-4gTgs8GfYi0ZfflFc39duRPWYhgwmZuFeNNOgKfJBYU=";
    };
    "volk-1.3.296.0.tar.gz" = fetchurl {
      url = "https://github.com/zeux/volk/archive/refs/tags/vulkan-sdk-1.3.296.0.tar.gz";
      hash = "sha256-j/0OgeKWiPSrqjnlmJNxYLCYIo83UDkDsQ1IHUhiq4U=";
    };
    "vma-3.1.0.tar.gz" = fetchurl {
      url = "https://github.com/GPUOpen-LibrariesAndSDKs/VulkanMemoryAllocator/archive/refs/tags/v3.1.0.tar.gz";
      hash = "sha256-rhNOzDfFVjTxCOkm+F1diHtnA2DnfNEHr/rzqVOVlfI=";
    };
    "glslang-15.0.0.tar.gz" = fetchurl {
      url = "https://github.com/KhronosGroup/glslang/archive/refs/tags/15.0.0.tar.gz";
      hash = "sha256-wxyMLomvkHUHwGMSc5iVJu59XN99+V7OzWKP17gR4GQ=";
    };
  };
in
stdenv.mkDerivation {
  pname = "colo-port";
  # Orre Launcher's game version for this commit.
  version = "2026.12.11.1";

  src = fetchgit {
    url = "https://git.softwareauralabs.com/chase/pokemon-colosseum.git";
    rev = "efbf022113e55771974c1693666177b001b600e9";
    hash = "sha256-iyhu7qpGQ8yl8KPTvuJ5HjnagFfE0upqGFGUzcqbRf4=";
  };

  nativeBuildInputs = [
    cmake
    ninja
    python3
    rsync
    patch
    git
  ];
  buildInputs = [
    SDL2
    libglvnd
  ];

  dontUseCmakeConfigure = true;
  dontUseNinjaInstall = true;
  dontUseNinjaCheck = true;
  # Game objects are -fno-pic with 32-bit absolute addresses into MEM1 at
  # 0x80000000; upstream links them with plain gcc.
  hardeningDisable = [ "all" ];

  buildPhase = ''
    runHook preBuild
    mkdir -p deps
    cp -r --no-preserve=mode ${decomp} deps/pkmn-colosseum
    # The decomp's build.ninja, whose link lists the port reads; no game files.
    (cd deps/pkmn-colosseum && python3 configure.py >/dev/null)
    export COLO_PORT=$PWD DECOMP=$PWD/deps/pkmn-colosseum JOBS=$NIX_BUILD_CORES
    export COLO_SDL_INC=${lib.getDev SDL2}/include/SDL2
    export COLO_CLANG=${clang}/bin/clang
    export COLO_CLANG_INC=${lib.getLib clang}/lib/clang/${lib.versions.major clang.version}/include
    sh ./build.sh -DSMS_GX_VULKAN_DEPS=${vulkanDeps}
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    install -Dm755 build/colosseum $out/bin/colosseum
    install -Dm644 -t $out/share/colo-port bindings.txt README.md
    install -Dm644 ext/inter/LICENSE.txt $out/share/licenses/colo-port/Inter-OFL.txt
    install -Dm644 ext/mgba/LICENSE $out/share/licenses/colo-port/mGBA-MPL-2.0.txt
    runHook postInstall
  '';

  # volk opens the Vulkan loader and the GameCube adapter code libusb, both by soname.
  postFixup = ''
    patchelf --add-rpath ${
      lib.makeLibraryPath [
        vulkan-loader
        libusb1
      ]
    } $out/bin/colosseum
  '';

  meta = {
    description = "Native PC port of Pokémon Colosseum (GC6E01), off the pkmn-colosseum decomp";
    homepage = "https://github.com/chasem-dev/orre-launcher";
    # The port names no licence; the decomp is MIT, mGBA MPL-2.0, Inter OFL.
    license = lib.licenses.unfree;
    platforms = [ "x86_64-linux" ];
    mainProgram = "colosseum";
  };
}
