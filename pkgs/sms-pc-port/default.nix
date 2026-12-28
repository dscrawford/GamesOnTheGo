# sms-pc-port, the native Super Mario Sunshine port off the GMSE01 decomp, as
# SMS Launcher pins it (src/game-release.json). Only its source and a builder:
# upstream ships no binary, as a built game is the game, so the first launch
# compiles it on the player's machine (src/client/env/games/gamecube/
# usa.super_mario_sunshine.pc.nix), like sm64coopdx.
{
  lib,
  stdenvNoCC,
  fetchFromGitHub,
  writeShellApplication,
  stdenv,
  cmake,
  gnumake,
  python3,
  gnupatch,
  binutils,
  SDL2,
  libGL,
  libglvnd,
}:
let
  version = "2026.12.21.1";
  port = fetchFromGitHub {
    owner = "chasem-dev";
    repo = "sms-pc-port";
    rev = "8068404d869fe82cc0162e2bc1a996383e0d1195";
    hash = "sha256-JYbtm5r/V70U+/1kFW4GGnDy2cVKxtjvZD+UKHSFNiE=";
  };
  # The port's submodules, at the commits it records.
  decomp = fetchFromGitHub {
    owner = "chasem-dev";
    repo = "sms-english";
    rev = "967436b8c623834d38a57d34923775f45eca8861";
    hash = "sha256-WIYCMtye9ZM4kmLqTaj96keUawLOocSW3hg9jgNtN94=";
  };
  sdk = fetchFromGitHub {
    owner = "chasem-dev";
    repo = "sms-mod-sdk";
    rev = "8f87edda3f6a80ad86b2d5ab9ffe9ec8fd47ccc6";
    hash = "sha256-SqaLZL9IN1WJZDzpN5wKnY+JdRgWA5GECV8LlA2HnlY=";
  };
  src = stdenvNoCC.mkDerivation {
    pname = "sms-pc-port-src";
    inherit version;
    dontUnpack = true;
    installPhase = ''
      cp -r ${port} $out
      chmod -R u+w $out
      rm -rf $out/decomp $out/sdk
      cp -r ${decomp} $out/decomp
      cp -r ${sdk} $out/sdk
    '';
  };
  runtimeLibs = [
    SDL2
    libGL
    libglvnd
  ];
in
writeShellApplication {
  name = "gotg-build-sms";
  runtimeInputs = [
    stdenv.cc
    cmake
    gnumake
    python3
    gnupatch
    binutils
  ];
  # usage: gotg-build-sms <out-dir>. No disc: the game reads it at run time.
  text = ''
    out="''${1:?usage: gotg-build-sms <out-dir>}"
    work="$(mktemp -d)"
    trap 'chmod -R u+w "$work" 2>/dev/null; rm -rf "''${work:?}"' EXIT
    cp -r ${src}/. "$work/src"
    chmod -R u+w "$work/src"
    export CMAKE_PREFIX_PATH="${
      lib.makeSearchPathOutput "dev" "" runtimeLibs
    }:${lib.makeSearchPath "" runtimeLibs}"
    export CPATH="${lib.makeSearchPathOutput "dev" "include" runtimeLibs}"
    export LIBRARY_PATH="${lib.makeLibraryPath runtimeLibs}"
    # 64-bit: upstream's Linux default is 32-bit, which needs the GPU driver's
    # 32-bit libraries; its launcher builds 64-bit. Vulkan off: its
    # dependencies download at configure time, and GL is the default renderer.
    cmake -S "$work/src" -B "$work/build" -DSMS_ARCH=64 -DSMS_GX_VULKAN=OFF \
      -DSMS_GX_BUILD_TESTS=OFF -DSMS_BUNDLE_DISC= -DSMS_GAME_VERSION=${version} \
      -DCMAKE_BUILD_RPATH="${lib.makeLibraryPath runtimeLibs}"
    cmake --build "$work/build" --target sms --parallel "''${GOTG_BUILD_JOBS:-$(nproc)}"
    mkdir -p "$out"
    cp "$work/build/sms" "$out/"
    cp -r "$work/src/assets" "$work/src/settings.txt" "$work/src/bindings.txt" "$out/"
    chmod -R u+w "$out"
  '';
  passthru = {
    inherit version src;
  };
}
