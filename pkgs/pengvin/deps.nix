# What `pengvin setup` would otherwise fetch or build on the player's machine at
# the first launch: AMD FSR's files and the Ray Regeneration denoiser, as
# setup's fsr4 and rr steps lay them out (setup/sdk.rs, setup/rr.rs), each
# download by the digest setup pins. Not by running setup: PengVIn needs AVX2,
# and a builder may not have it.
{
  pkgs,
  src,
  version,
}:
let
  fsr = "https://raw.githubusercontent.com/GPUOpen-LibrariesAndSDKs/FidelityFX-SDK/7539ae8b6568ad29ed78a753404351daf3b5cca7/Kits/FidelityFX";
  codeload = repo: rev: "https://codeload.github.com/${repo}/tar.gz/${rev}";
  downloads = map pkgs.fetchurl [
    # AMD FSR (Sdk::fsr4): upscaler, frame generation, licence.
    {
      url = "${fsr}/signedbin/amd_fidelityfx_upscaler_vk.dll";
      sha256 = "4a7e895af6e0b615d40a84d59eb8c2b1054ad91cdd0c739567940270d51bdab7";
    }
    {
      url = "${fsr}/signedbin/amd_fidelityfx_framegeneration_vk.dll";
      sha256 = "d002dabff8c5e71eaa715fc99438cd4dc81230262a7897b16bc402efec3498b4";
    }
    {
      url = "${fsr}/docs/license.md";
      sha256 = "32357259b965d6a8001e9e508ba60eda6034027c5923a7d226ffbaff813c2bfb";
    }
    # Ray Regeneration (rr::downloads): headers, the denoiser, its sources.
    {
      url = "${fsr}/api/include/ffx_api.h";
      sha256 = "4d9dcf243ef5efbf03340a02f16b51a22053243a22e8a9a0b3ce91c26982b4bf";
    }
    {
      url = "${fsr}/api/include/ffx_api_types.h";
      sha256 = "53f07c113a9ba493f297656e4481b6539aed0afc9f3cc8da682aa477d270c46c";
    }
    {
      url = "${fsr}/denoisers/include/ffx_denoiser.h";
      sha256 = "64deddd5482a302903b06d1a319b83e66d1792f493447204a2356de2d48f3ca5";
    }
    {
      url = "${fsr}/signedbin/amd_fidelityfx_denoiser_dx12.dll";
      sha256 = "4ca5182d5c8a855441e0c82673716e4776f9afcfadfdb4225d2fc6113b0f853c";
    }
    {
      url = codeload "HansKristian-Work/dxil-spirv" "53aac41815f8203dff4e081969438ed5063dbff3";
      name = "dxil-spirv.tar.gz";
      sha256 = "c44afc2acdefcfa9cef106eb93bdecc62c768f86467d132d57ff3066d0d5494e";
    }
    {
      url = codeload "KhronosGroup/SPIRV-Headers" "c63848ecf2200425511319fd8bf2c17b751e501e";
      name = "spirv-headers.tar.gz";
      sha256 = "e62af3ae847d3dd4b4cf87ee70a3180bd527594c9f18c20f7434224a2ab20139";
    }
    {
      url = codeload "doitsujin/dxbc-spirv" "d82d9eaa6cab5c7277a6839f328e1b4d2f146894";
      name = "dxbc-spirv.tar.gz";
      sha256 = "3ff8a9c75845a9b9f3dd0f4fdb82fdbe9d8ee24a31cc6f13473ee62945966022";
    }
    {
      url = codeload "KhronosGroup/glslang" "8a85691a0740d390761a1008b4696f57facd02c4";
      name = "glslang.tar.gz";
      sha256 = "1d1497cfb763cdc80782a86ec269b053f3cae0e7cbef2278bf0eb1855ab0bfcb";
    }
  ];
in
pkgs.stdenv.mkDerivation {
  pname = "pengvin-deps";
  inherit version;
  dontUnpack = true;
  dontConfigure = true;
  nativeBuildInputs = with pkgs; [
    cmake
    ninja
    glslang
    python3
  ];
  buildInputs = with pkgs; [
    vulkan-headers
    vulkan-loader
  ];
  passthru = { inherit downloads; };
  # rr::build, step by step, in the work folder it makes.
  buildPhase = ''
    runHook preBuild
    declare -gA got
    for d in ${pkgs.lib.concatStringsSep " " downloads}; do got[''${d#*-}]=$d; done
    mkdir work && cd work
    cp ${src}/apps/pengvin/src/setup/rr/* .
    mkdir -p api/include denoisers/include
    cp ''${got[ffx_api.h]} api/include/ffx_api.h
    cp ''${got[ffx_api_types.h]} api/include/ffx_api_types.h
    cp ''${got[ffx_denoiser.h]} denoisers/include/ffx_denoiser.h
    unpack() { mkdir -p "$2" && tar xzf "$1" --strip-components=1 -C "$2"; }
    unpack ''${got[dxil-spirv.tar.gz]} dxil-spirv
    unpack ''${got[spirv-headers.tar.gz]} dxil-spirv/third_party/spirv-headers
    unpack ''${got[dxbc-spirv.tar.gz]} dxil-spirv/subprojects/dxbc-spirv
    # Setup builds its own glslang only when the one on PATH cannot read fp8.
    glslangValidator -V --target-env vulkan1.2 -o matrix.spv matrix.comp ||
      unpack ''${got[glslang.tar.gz]} glslang
    patch --batch --fuzz=0 -s -p1 -d dxil-spirv -i ../rdna4.patch
    cmake -S . -B build -G Ninja -DCMAKE_BUILD_TYPE=Release -DDXIL_SPIRV_CLI=OFF
    cmake --build build --target pengvin_rr -j $NIX_BUILD_CORES
    runHook postBuild
  '';
  installPhase = ''
    runHook preInstall
    mkdir -p $out/fsr4 $out/rr
    for f in amd_fidelityfx_upscaler_vk.dll amd_fidelityfx_framegeneration_vk.dll license.md; do
      cp ''${got[$f]} $out/fsr4/$f
    done
    cp ''${got[amd_fidelityfx_denoiser_dx12.dll]} $out/rr/amd_fidelityfx_denoiser_dx12.dll
    cp ''${got[license.md]} $out/rr/license.md
    cp build/libpengvin_rr.so $out/rr/
    python3 ${./rr-stamp.py} ${src}/apps/pengvin/src/setup/rr.rs >$out/rr/ray-regeneration.source
    runHook postInstall
  '';
  meta.platforms = [ "x86_64-linux" ];
}
