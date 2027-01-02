# Savage Wind, built as upstream's flake.nix does; `setup` compiles the game code
# from the player's ExeFS on first launch with the swgen and zig installed beside it.
{
  lib,
  stdenv,
  fetchFromGitHub,
  fetchurl,
  clang,
  lld,
  pkg-config,
  imagemagick,
  makeWrapper,
  python3,
  sdl3,
  ffmpeg,
  shaderc,
  vulkan-loader,
  vulkan-headers,
  zlib,
}:
let
  version = "0.7.3-beta.1";

  # tools/fetch_zig.sh's pin: the gamelib setup builds must match the runtime's.
  zig = fetchurl {
    url = "https://ziglang.org/download/0.17.0/zig-x86_64-linux-0.17.0.tar.xz";
    hash = "sha256-HL6d+fJ+a3jRTMvKQ7ZwOkBO957xxGPekB1/CI1OICY=";
  };
  swgenPython = python3.withPackages (p: [
    p.lz4
    p.capstone
    p.unicorn
  ]);
  runtimeLibs = [
    sdl3
    ffmpeg
    shaderc
    vulkan-loader
    zlib
    stdenv.cc.cc.lib
  ];
in
stdenv.mkDerivation {
  pname = "savagewind";
  inherit version;

  src = fetchFromGitHub {
    owner = "Revivedx";
    repo = "SavageWindRecomp";
    rev = "v${version}";
    hash = "sha256-qMDeNGjrQgOhvTQ5+lCyBSD67CQyg56+hpxoZubbx9I=";
  };

  nativeBuildInputs = [
    clang
    lld
    pkg-config
    imagemagick
    makeWrapper
  ];
  buildInputs = [
    sdl3
    ffmpeg
    shaderc
    vulkan-loader
    vulkan-headers
    zlib
  ];

  dontConfigure = true;
  buildPhase = ''
    runHook preBuild
    make -j''${NIX_BUILD_CORES:-1}
    runHook postBuild
  '';

  # What upstream's flake installs: the runtime finds every one of these
  # beside its own binary (runtime/paths.c rt_resource, runtime/gamebuild.c).
  installPhase = ''
    runHook preInstall
    b=$out/bin
    mkdir -p $b/colour-luts $b/gamelib-src $b/swgen
    cp build/savagewind $b/savagewind
    cp docs/icon/icon_1024.png $b/icon.png
    cp docs/media/wordmark.png docs/media/wordmark_config.png docs/media/wordmark_boot.png \
      docs/media/default_splash.jpg $b/
    for f in FiraSans/FiraSans-SemiBold.ttf FiraSans/FiraSans-Medium.ttf \
      NotoSansThai/NotoSansThai-Medium.ttf NotoSansHebrew/NotoSansHebrew-Medium.ttf \
      FontAwesome/fa-solid-900.ttf; do
      cp third_party/fonts/$f $b/
    done
    cp third_party/fonts/FiraSans/OFL.txt $b/FiraSans-OFL.txt
    cp third_party/fonts/NotoSansThai/OFL.txt $b/NotoSansThai-OFL.txt
    cp third_party/fonts/NotoSansHebrew/OFL.txt $b/NotoSansHebrew-OFL.txt
    cp third_party/fonts/FontAwesome/LICENSE.txt $b/FontAwesome-LICENSE.txt
    cp runtime/nvn/vulkan/vk_pipelines.seed $b/
    cp third_party/luts/*.cube third_party/luts/README.md $b/colour-luts/
    cp runtime/cpu.h runtime/simd.h runtime/simd_fp.h runtime/simd_softfma.h runtime/gamelib.h \
      tools/gamelib_entry.c runtime/hle/hle_symbols.txt $b/gamelib-src/
    cp tools/analyze.py tools/flags.py tools/game_sites.py tools/gen.py tools/layout.py \
      tools/lifter.py tools/nso.py tools/patches.py tools/regs.py tools/simd_c.py $b/swgen/
    cat > $b/swgen/swgen <<EOF
    #!${swgenPython}/bin/python3
    import os, sys
    here = os.path.dirname(os.path.realpath(__file__))
    sys.path.insert(0, here)
    os.execv(sys.executable, [sys.executable, os.path.join(here, "gen.py"), *sys.argv[1:]])
    EOF
    chmod +x $b/swgen/swgen
    tar -xJf ${zig} -C $b
    mv $b/zig-* $b/zig
    # Only glibc's headers and libc: the rest is ~300 MB setup never reads.
    L=$b/zig/lib
    for d in "$L"/libc/include/*; do
      case "$(basename "$d")" in *linux* | *glibc*) ;; *) rm -rf "$d" ;; esac
    done
    for d in "$L"/libc/*; do
      case "$(basename "$d")" in include | glibc) ;; *) rm -rf "$d" ;; esac
    done
    rm -rf "$L/libcxx" "$L/libcxxabi" "$L/libtsan" "$L/docs" $b/zig/doc
    runHook postInstall
  '';

  # -fuse-ld=lld skips the linker wrapper, so there is no RUNPATH to begin with.
  postFixup = ''
    patchelf --set-rpath "${lib.makeLibraryPath runtimeLibs}" $out/bin/savagewind
    wrapProgram $out/bin/savagewind --prefix LD_LIBRARY_PATH : /run/opengl-driver/lib
  '';

  passthru.runtimeLibs = lib.makeLibraryPath runtimeLibs;

  meta = {
    description = "Breath of the Wild (Switch 1.9.0) statically recompiled; bring your own game files";
    homepage = "https://github.com/Revivedx/SavageWindRecomp";
    mainProgram = "savagewind";
    platforms = [ "x86_64-linux" ];
  };
}
