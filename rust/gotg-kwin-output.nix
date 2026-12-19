{
  lib,
  rustPlatform,
  pkg-config,
  wayland,
}:

rustPlatform.buildRustPackage {
  pname = "gotg-kwin-output";
  version = "0.3.0";
  src = import ./source.nix { inherit lib; };
  cargoLock.lockFile = ./Cargo.lock;
  cargoBuildFlags = [ "-p" "gotg-kwin-output" ];
  cargoTestFlags = [ "-p" "gotg-kwin-output" ];

  nativeBuildInputs = [ pkg-config ];
  buildInputs = [ wayland ];

  meta = {
    description = "Make and hold a KWin virtual output for a streamed game's session";
    mainProgram = "gotg-kwin-output";
    platforms = lib.platforms.linux;
  };
}
