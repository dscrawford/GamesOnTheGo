# ZeldaWWHDRecomp's runtime, setup and pinned zig, built like its Linux release
# (release.yml). No game code: setup compiles that on the first launch.
# default.nix then points its programs at Nix's dynamic linker.
{
  lib,
  stdenvNoCC,
  fetchFromGitHub,
  fetchzip,
  writeShellScript,
  cmake,
  ninja,
  python3,
  pkg-config,
  git,
  curl,
  sdl3,
  vulkan-loader,
}:
let
  version = "0.6.2-devel.5e8c7386";
  toolchain = "zig-0.16.0";

  # tools/installer/toolchains.json's pin: setup refuses any other zig, and
  # game code from another compiler would not link against this runtime.
  zig = fetchzip {
    url = "https://ziglang.org/download/0.16.0/zig-x86_64-linux-0.16.0.tar.xz";
    hash = "sha256-Bgb91FvN9FDW0bCoP3tdr+5XLZqd5LKoKlzv472t6s0=";
  };
  zigTarget = "x86_64-linux-gnu.2.35";

  # FetchContent's pins (cmake/WindowsDependencies.cmake, cmake/Zstd.cmake), given
  # as source dirs because the build has no network.
  deps = {
    GLSLANG = fetchzip {
      url = "https://github.com/KhronosGroup/glslang/archive/refs/tags/16.0.0.tar.gz";
      hash = "sha256-/DwdyuSGCx22zsXZrcZGTECfsIqvzPQzTZ2mU8EkjxY=";
    };
    ZLIB = fetchzip {
      url = "https://github.com/madler/zlib/archive/refs/tags/v1.3.1.tar.gz";
      hash = "sha256-TkPLWSN5QcPlL9D0kc/yhH0/puE9bFND24aj5NVDKYs=";
    };
    LZ4 = fetchzip {
      url = "https://github.com/lz4/lz4/archive/refs/tags/v1.10.0.tar.gz";
      hash = "sha256-/dG1n59SKBaEBg72pAWltAtVmJ2cXxlFFhP+klrkTos=";
    };
    ZSTD = fetchzip {
      url = "https://github.com/facebook/zstd/releases/download/v1.5.7/zstd-1.5.7.tar.gz";
      hash = "sha256-tNFWIT9ydfozB8dWcmTMuZLCQmQudTFJIkSr0aG7S44=";
    };
  };
  vulkanHeaders = fetchzip {
    url = "https://github.com/KhronosGroup/Vulkan-Headers/archive/refs/tags/v1.4.363.tar.gz";
    hash = "sha256-E/SBlMW1oUeUT0MtWzQp0k+OSZLc9ho7g+1oTd7z7+Y=";
  };

  zcc = writeShellScript "zcc" ''exec ${zig}/zig cc -target ${zigTarget} "$@"'';
  zcxx = writeShellScript "zcxx" ''exec ${zig}/zig c++ -target ${zigTarget} "$@"'';
  zar = writeShellScript "zar" ''exec ${zig}/zig ar "$@"'';
  zranlib = writeShellScript "zranlib" ''exec ${zig}/zig ranlib "$@"'';

  common = [
    "-GNinja"
    "-DCMAKE_BUILD_TYPE=Release"
    "-DWWHD_VERSION=${version}"
    "-DCMAKE_C_COMPILER=${zcc}"
    "-DCMAKE_CXX_COMPILER=${zcxx}"
    "-DCMAKE_AR=${zar}"
    "-DCMAKE_RANLIB=${zranlib}"
    "-DWWHD_BUNDLED_DEPS=ON"
    "-DCMAKE_PREFIX_PATH=${lib.getDev sdl3};${lib.getLib sdl3}"
    "-DVulkan_INCLUDE_DIR=${vulkanHeaders}/include"
    "-DVulkan_LIBRARY=${lib.getLib vulkan-loader}/lib/libvulkan.so.1"
    "-DFETCHCONTENT_FULLY_DISCONNECTED=ON"
  ];
  # Writable copies: zlib's CMakeLists renames a file in its own source.
  depFlags = lib.concatMapStringsSep " " (n: "-DFETCHCONTENT_SOURCE_DIR_${n}=$deps/${n}") (
    lib.attrNames deps
  );
  copyDeps = lib.concatStringsSep "\n" (
    lib.mapAttrsToList (n: d: "cp -r ${d} $deps/${n}; chmod -R u+w $deps/${n}") deps
  );
  # The `decomp` submodule at the commit the port records.
  decomp = fetchFromGitHub {
    owner = "ZeldaWWHDDecomp";
    repo = "wwhd";
    rev = "23f266861662c8da5ee87f363e603319e34fd957";
    hash = "sha256-i5yKhWG1DnGD/ZWO5vwSZ7Kl+1SgMGaRaYkrv7odTdA=";
  };
in
stdenvNoCC.mkDerivation {
  pname = "wwhd";
  inherit version;

  # devel after #1150, co-op for direct play; no tagged release has it yet.
  # Tarballs, not fetchSubmodules: git over the sandbox's proxy fails TLS.
  src = fetchFromGitHub {
    owner = "ZeldaWWHDRecomp";
    repo = "ZeldaWWHDRecomp";
    rev = "5e8c7386248b67073edde63e1a9f38855a2cb6bb";
    hash = "sha256-9kXyQ8JbZwuqXoTn3plIGSkl4J1UAP+99llW03U8H0Y=";
  };
  inherit decomp;
  postUnpack = ''
    chmod -R u+w $sourceRoot
    rm -rf $sourceRoot/decomp
    cp -r $decomp $sourceRoot/decomp
    chmod -R u+w $sourceRoot/decomp
    # package.py pins the decompilation by `git archive` of a clean checkout;
    # the commit is ours, so its revision is put back to upstream's below.
    git -C $sourceRoot/decomp init -q
    git -C $sourceRoot/decomp add -A -f
    git -C $sourceRoot/decomp -c user.name=nix -c user.email=nix@localhost commit -q -m pin --date=@0
  '';

  nativeBuildInputs = [
    cmake
    ninja
    python3
    pkg-config
    git
  ];
  buildInputs = [ curl ];
  dontUseCmakeConfigure = true;

  buildPhase = ''
    runHook preBuild
    export HOME=$TMPDIR ZIG_GLOBAL_CACHE_DIR=$TMPDIR/zig-cache ZIG_LOCAL_CACHE_DIR=$TMPDIR/zig-local
    export CMAKE_INCLUDE_PATH=${lib.getDev curl}/include
    deps=$TMPDIR/deps
    mkdir -p $deps
    ${copyDeps}

    python3 tools/recomp/stubgen.py build/gen-stub --online-hooks
    cmake -S . -B build/rel ${lib.escapeShellArgs common} ${depFlags} -DGEN_DIR=$PWD/build/gen-stub \
      -DWWHD_SETUP_GUI=ON -DWWHD_RANDO=ON -DWWHD_ONLINE=ON -DWWHD_ONLINE_SERVER_BUILD=OFF
    # What package.py ships, not the ~800 unit tests a full build compiles.
    cmake --build build/rel -j $NIX_BUILD_CORES --target wwhd wwhd-setup wwhd-extract wwhd_yaz0 wwhd-rando wwhd-rando-data

    # The decomp version's runtime, without game units (setup isolates and
    # links them from the player's disc).
    : > $TMPDIR/no-decomp-units.txt
    python3 tools/recomp/stubgen.py build/gen-stub-decomp --decomp-hooks $TMPDIR/no-decomp-units.txt
    for mode in plain fast; do
      dir=build/rel-decomp; fast=OFF
      if [ $mode = fast ]; then dir=build/rel-decomp-fast; fast=ON; fi
      cmake -S . -B $dir ${lib.escapeShellArgs common} ${depFlags} -DGEN_DIR=$PWD/build/gen-stub-decomp \
        -DWWHD_DECOMP=ON -DWWHD_DECOMP_RUNTIME_ONLY=ON -DWWHD_DECOMP_FAST=$fast
      cmake --build $dir --target wwhd -j $NIX_BUILD_CORES
    done

    python3 tools/release/package.py --build build/rel --platform linux-x86_64 --version ${version} \
      --out dist --toolchain ${toolchain} --setup-gui build/rel/wwhd-setup --no-zip \
      --decomp-build build/rel-decomp --decomp-fast-build build/rel-decomp-fast \
      --runtime-file ${lib.getLib sdl3}/lib/libSDL3.so.0 \
      --linkonly-lib ${lib.getLib vulkan-loader}/lib/libvulkan.so.1
    # Setup downloads that revision's archive and checks it against the tree
    # digest, which is of the files alone and so already upstream's.
    python3 - dist/WindWakerHD-*/sdk/manifest.json <<'PY'
    import json, sys
    path = sys.argv[1]
    m = json.load(open(path))
    rev = "${decomp.rev}"
    m["decomp"]["revision"] = rev
    m["decomp"]["url"] = "https://github.com/ZeldaWWHDDecomp/wwhd/archive/%s.tar.gz" % rev
    json.dump(m, open(path, "w"), indent=1)
    PY
    python3 tools/release/guard.py dist/WindWakerHD-*/
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    mkdir -p $out/share
    cp -r dist/WindWakerHD-*/ $out/share/wwhd
    runHook postInstall
  '';

  passthru = {
    inherit zig toolchain;
    # What the game setup links loads at run time: it was linked by zig, not
    # stdenv, so nothing wrote an rpath. libcurl is dlopened (mod catalogue).
    runtimeLibs = lib.makeLibraryPath [
      sdl3
      vulkan-loader
      curl
    ];
  };

  meta = {
    description = "Static recompilation of The Legend of Zelda: The Wind Waker HD (Wii U), runtime and setup";
    homepage = "https://github.com/ZeldaWWHDRecomp/ZeldaWWHDRecomp";
    license = lib.licenses.mpl20;
    platforms = [ "x86_64-linux" ];
  };
}
