# GOTG's crates through crane: the workspace's dependencies are one derivation
# keyed on Cargo.lock alone, so an edit to a crate recompiles that crate and
# nothing it depends on (docs/build-speed.md). The binaries skip their tests;
# `checks.rust` runs every crate's.
{
  pkgs,
  crane,
  sdl3s,
}:
let
  inherit (pkgs) lib;
  craneLib = crane.mkLib pkgs;
  sources = import ./source.nix { inherit (pkgs) lib runCommand; };

  common = {
    pname = "gotg-rust";
    version = "0.3.0";
    src = sources.workspace;
    strictDeps = true;
    nativeBuildInputs = [ pkgs.pkg-config ];
    buildInputs = [
      sdl3s.overlay
      pkgs.wayland
    ];
  };

  # Release, for the binaries; dev, for clippy and the tests.
  deps = craneLib.buildDepsOnly common;
  devDeps = craneLib.buildDepsOnly (common // { CARGO_PROFILE = "dev"; });

  # What the kill switch's build.rs reads: the palette, the drawings and the
  # font it shares with the picker.
  assets = {
    GOTG_THEME = ../config/theme.yaml;
    GOTG_ICON_RULES = ../config/icons.yaml;
    GOTG_ICON_ART = ../src/ui/assets/icons;
    GOTG_CONTROLLER_ART = ../src/ui/assets/controllers;
    GOTG_CONTROLLER_CONFIG = ../config/controllers;
    GOTG_FONT = "${pkgs.freefont_ttf}/share/fonts/truetype/FreeSansBold.ttf";
  };

  crate =
    pname: args:
    craneLib.buildPackage (
      common
      // {
        inherit pname;
        src = sources.crate pname;
        # Read here, not from the generated source, so evaluating needs no build.
        cargoToml = ./crates + "/${pname}/Cargo.toml";
        cargoVendorDir = craneLib.vendorCargoDeps { cargoLock = ./Cargo.lock; };
        cargoArtifacts = deps;
        cargoExtraArgs = "--locked -p ${pname}";
        doCheck = false;
      }
      // args
    );
in
{
  inherit deps devDeps;

  inherit crate assets;

  # fmt, clippy with warnings as errors, and every crate's tests, in one gate.
  check = craneLib.mkCargoDerivation (
    common
    // assets
    // {
      pname = "check-rust";
      cargoArtifacts = devDeps;
      CARGO_PROFILE = "dev";
      nativeBuildInputs = common.nativeBuildInputs ++ [
        pkgs.clippy
        pkgs.rustfmt
      ];
      buildPhaseCargoCommand = ''
        cargo fmt --all --check
        cargo clippy --locked --offline --all-targets -- -D warnings
        cargo test --locked --offline --workspace
      '';
      doInstallCargoArtifacts = false;
      installPhaseCommand = "touch $out";
    }
  );
}
