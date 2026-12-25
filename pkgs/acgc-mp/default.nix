# ACGC-PC-Multiplayer, built for Windows from its source (run under wine64):
# the Linux build is broken upstream. Built here rather than taken from the
# release for music-volume.patch, so a split-screen guest plays no music.
# Reads disc, saves and settings from its cwd.
{
  lib,
  pkgsCross,
  fetchFromGitHub,
  fetchurl,
  cmake,
  ninja,
  python3,
  unzip,
}:
let
  win = pkgsCross.ucrt64;
  version = "0.4.1";
  # Its SDL2.dll: nixpkgs' would be sdl2-compat, which needs SDL3 as well.
  release = fetchurl {
    url =
      "https://github.com/vsimochi/ACGC-PC-Multiplayer/releases/download/"
      + "v${version}/ACGC-PC-Multiplayer-${version}-win64.zip";
    hash = "sha256-7axvQNucH6yjgptXzhnrbpaCCtrNMpqI+83AXNdAhhY=";
  };
in
win.stdenv.mkDerivation {
  pname = "acgc-mp";
  inherit version;

  src = fetchFromGitHub {
    owner = "vsimochi";
    repo = "ACGC-PC-Multiplayer";
    rev = "5e5ac5660b8d4c5035655cd52b9bb069ee4a8bee"; # v0.4.1
    hash = "sha256-2oDPHyitDHVk9Vk9TprtoVyF6kZULJETye+JethHB3M=";
  };

  patches = [
    # The audio thread wrote 8-byte messages into 4-byte variables.
    ./osmesg-64bit.patch
    # A music_volume setting, applied to the two BGM groups only.
    ./music-volume.patch
  ];

  # Upstream builds on Windows, whose file names ignore case.
  postPatch = ''
    ln -s Msl include/PowerPC_EABI_Support/msl
    mkdir -p include/dolphin/BASE && ln -s ../base/PPCArch.h include/dolphin/BASE/ppcarch.h
    ln -s GBA include/gba && ln -s GBAPriv.h include/GBA/gbaPriv.h
  '';

  nativeBuildInputs = [
    cmake
    ninja
    python3
    unzip
  ];
  buildInputs = [
    win.SDL2
    win.windows.pthreads
  ];

  cmakeDir = "../pc";
  # Upstream sets no build type; its flags carry -O2.
  cmakeBuildType = "None";
  # The release's flags: MSYS2 builds with the stack protector on.
  hardeningDisable = [ "all" ];
  env.NIX_CFLAGS_COMPILE = "-fstack-protector-strong";
  # The release is the 64-bit low-address build.
  cmakeFlags = [ "-DPC_ALLOW_64BIT=ON" ];

  installPhase = ''
    runHook preInstall
    mkdir -p $out/share/acgc-mp
    cp -r bin/AnimalCrossing.exe bin/shaders $out/share/acgc-mp/
    cp ${win.windows.mcfgthreads}/bin/libmcfgthread-2.dll $out/share/acgc-mp/
    cp ${win.stdenv.cc.cc.lib}/${win.stdenv.hostPlatform.config}/lib/libssp-0.dll $out/share/acgc-mp/
    unzip -j ${release} SDL2.dll version.txt -d $out/share/acgc-mp
    runHook postInstall
  '';

  meta = {
    description = "Animal Crossing (GameCube) PC port with online multiplayer, Windows build";
    homepage = "https://github.com/vsimochi/ACGC-PC-Multiplayer";
  };
}
