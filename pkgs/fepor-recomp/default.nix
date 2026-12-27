# fepor-recomp, the static recompilation of Fire Emblem: Path of Radiance:
# the disc's main.dol lifted and compiled to native code in process
# (Cranelift), a Rust runtime, wgpu for GX. Built from the tagged source
# against GOTG's game SDL3 rather than upstream's bundled one.
{
  lib,
  rustPlatform,
  clangStdenv,
  runCommand,
  python3,
  fetchFromGitHub,
  pkg-config,
  makeWrapper,
  sdl3,
  vulkan-loader,
  libglvnd,
  libxkbcommon,
  wayland,
  libx11,
  libxcursor,
  libxi,
  libxrandr,
}:
let
  # wgpu and winit dlopen these by name.
  dlopened = [
    vulkan-loader
    libglvnd
    libxkbcommon
    wayland
    libx11
    libxcursor
    libxi
    libxrandr
  ];
in
# runtime/include/fepor/ppc.h uses clang vector extensions; GCC refuses it.
(rustPlatform.buildRustPackage.override { stdenv = clangStdenv; }) (finalAttrs: {
  pname = "fepor-recomp";
  version = "0.3.5";

  src = fetchFromGitHub {
    owner = "haegemonia76";
    repo = "fepor-recomp";
    tag = "v${finalAttrs.version}";
    hash = "sha256-SG2vdtUA+kLUwCpvRnuFB4DxbkHaH+Mywps+8qXXtp0=";
  };
  cargoHash = "sha256-1HL9qzvzc22EOSmK6lc5QOml5NgnG7ju5ZoSWS74wgc=";

  nativeBuildInputs = [
    pkg-config
    makeWrapper
  ];
  buildInputs = [ sdl3 ];

  cargoBuildFlags = [
    "-p"
    "fepor-recomp"
    "-p"
    "fepor-game"
  ];
  # The suites want clang++ for the C++ backend and a disc for the rest.
  doCheck = false;

  # fepor-recomp runs fepor-game from beside itself.
  postFixup = ''
    for b in fepor-recomp fepor-game; do
      wrapProgram $out/bin/$b --suffix LD_LIBRARY_PATH : ${lib.makeLibraryPath dlopened}
    done
  '';

  # An empty, formatted card for a first launch: fepor-game creates a missing
  # card unformatted, and the game then stops to ask for a format (No selected).
  passthru.blankCard =
    runCommand "fepor-blank-card.raw" { nativeBuildInputs = [ python3 ]; }
      ''
        python3 -I ${./blank-card.py} card.raw
        ${finalAttrs.finalPackage}/bin/fepor-recomp card-info card.raw | tee info
        grep -qx "16 Mbit (251 blocks), formatted" info
        grep -qx "header ok; directory \[true, true\]; BAT \[true, true\]; 251 free blocks" info
        install -m444 card.raw $out
      '';

  meta = {
    description = "Static recompilation of Fire Emblem: Path of Radiance (GameCube) into a native program";
    homepage = "https://github.com/haegemonia76/fepor-recomp";
    license = lib.licenses.gpl2Plus;
    platforms = [ "x86_64-linux" ];
    mainProgram = "fepor-game";
  };
})
