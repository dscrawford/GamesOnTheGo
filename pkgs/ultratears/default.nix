# UltraTears: Tears of the Kingdom 1.4.3 statically recompiled, as its source
# build (tools/setup.py) with the tools pinned in Nix instead of downloaded.
# No game code: setup lifts, compiles and packs it from the player's dump on
# first launch, in a writable copy of this source.
{
  lib,
  callPackage,
  fetchFromGitHub,
  symlinkJoin,
  writeShellScript,
  stdenv,
  runCommand,
  python314,
  llvmPackages_23,
  ninja,
  vulkan-loader,
  sdl3,
}:
let
  version = "0.4.0";
  src = fetchFromGitHub {
    owner = "kuraeow";
    repo = "ultratears";
    rev = "v${version}";
    hash = "sha256-uCLwtbgr4Reac2QBXarJ+PtSi+wZdcfuKNXEGubt9iQ=";
  };
  # deps_install.LLVM_NEEDS in one bin/ (ULTRS_LLVM), unwrapped: the kit's
  # sysroot is the target. nixpkgs' unwrapped clang names no interpreter, so a
  # link gets Nix's, and bc7build and the game start here (upstream's LLVM
  # would give sniper's /lib64 one). -B: -fuse-ld=lld looks beside the real clang.
  clang = llvmPackages_23.clang-unwrapped;
  linkFixed =
    name:
    writeShellScript name ''
      link=1
      for a in "$@"; do
        case "$a" in -c | -S | -E | -M | -MM | -shared | -fsyntax-only) link="" ;; esac
      done
      exec ${clang}/bin/${name} -B${llvmPackages_23.lld}/bin ''${link:+-Wl,--dynamic-linker=${stdenv.cc.bintools.dynamicLinker}} "$@"
    '';
  llvm = symlinkJoin {
    name = "ultrs-llvm-${clang.version}";
    paths = [
      clang
      llvmPackages_23.lld
      llvmPackages_23.llvm
      ninja
    ];
    postBuild = ''
      rm $out/bin/clang $out/bin/clang++
      ln -s ${linkFixed "clang"} $out/bin/clang
      ln -s ${linkFixed "clang++"} $out/bin/clang++
    '';
  };
  # deps_install.PACKAGES on a 3.14, so python_for takes it over deps/python.
  python = python314.withPackages (p: [
    p.lz4
    p.capstone
    p.unicorn
  ]);
  kit = callPackage ./kit.nix { inherit llvm src; };
  xlate = callPackage ./xlate.nix { inherit src version; };
in
runCommand "ultratears-${version}"
  {
    inherit version;
    passthru = {
      inherit src llvm python kit xlate;
      # Ahead of the sniper SDL3 setup puts beside the game, which finds no X11 or Wayland here.
      runtimeLibs = lib.makeLibraryPath [
        sdl3
        vulkan-loader
      ];
    };
    meta = {
      description = "Tears of the Kingdom (Switch 1.4.3) statically recompiled; bring your own game files";
      homepage = "https://github.com/kuraeow/ultratears";
      platforms = [ "x86_64-linux" ];
    };
  }
  ''
    mkdir -p $out/share
    ln -s ${src} $out/share/ultratears
  ''
