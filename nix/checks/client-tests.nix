# End-to-end against a stand-in File Browser — real HTTP, real resume, real
# checksums, no network — and against the real GOTG service for saves, since
# its conflict rules are the thing under test.
{
  pkgs,
  packages,
  danstickPkgs,
}:
let
  # The real client and the real danstick, gotg-pads and gotg-killswitch it
  # runs, built without re-running their own cargo suites: danstick's CI and the
  # `rust` check run those, and here they were most of this check's wall time.
  noCheck = drv: drv.overrideAttrs { doCheck = false; };
  danstick-rs = noCheck danstickPkgs.danstick-rs;
  # danstick's own wrapper (its flake.nix), around the danstick-rs above.
  danstick = pkgs.writeShellApplication {
    name = "danstick";
    text = ''
      export DANSTICK_BUILD_ID="${danstick-rs}"
      exec ${danstick-rs}/bin/danstick-rs "$@"
    '';
  };
  gotg-killswitch = noCheck packages.gotg-killswitch;
  padsManifests = import ../pads-manifests.nix {
    inherit (pkgs) lib;
    inherit packages;
  };
  gotg = packages.gotg.override {
    inherit danstick danstick-rs gotg-killswitch;
    gotg-pads = noCheck packages.gotg-pads;
  };
in
pkgs.runCommand "check-client-tests"
  {
    nativeBuildInputs = with pkgs; [
      bats
      parallel # bats --jobs runs test files concurrently through it
      jq
      curl
      (python3.withPackages (ps: [ ps.vdf ]))
      coreutils
      zip
      unzip
      gnutar
      zstd
      gnugrep
      gnused
      gawk
      diffutils
      util-linux # flock: firmware_ensure serializes on the platform cache
      gitMinimal # sync fingerprints a checkout by its commit
      ffmpeg # qa.bats synthesizes its fixtures and runs the analyzers
      imagemagick # qa.bats: the golden-frame phash comparison
      quickjs # stream.bats runs the KWin placement script against a stand-in workspace
      packages.gotg-proxy
      # pads-golden.bats: danstick writes Dolphin, Ryujinx and Cemu bindings.
      danstick-rs
      # The watcher itself, so its own process handling — a target already
      # gone, a target that exits while it waits — is tested against the real
      # binary rather than a stand-in.
      gotg-killswitch
      # install.bats sources the packaged installer rather than the checkout's
      # copy, so what is tested is what somebody would actually download.
      packages.gotg-install
      packages.gotg-uninstall
    ];
    GOTG_BIN = pkgs.lib.getExe gotg;
    GOTG_PADS_MANIFESTS = pkgs.writeText "pads-manifests.json" (builtins.toJSON padsManifests);
    passthru = { inherit padsManifests danstick-rs; };
    # play-anywhere.bats reads the script, which is outside the package.
    GOTG_PLAY_ANYWHERE = ../../src/client/play-anywhere.sh;
    # pads.bats holds ares to the controllers the overlay draws, outside the package too.
    GOTG_CONTROLLERS = ../../config/controllers;
  }
  ''
    cp -r ${../../tests/client} tests
    # contract.bats records through tests/contract's proxy and holds the client to its transcript.
    cp -r ${../../tests/contract} contract
    chmod -R u+w tests contract
    export HOME=$TMPDIR
    # Every test isolates under its own BATS_TEST_TMPDIR and picks
    # random ports, which is what makes running them concurrently
    # sound. Bounded rather than nproc: each test can boot a real
    # gotg-proxy, and the build sandbox shares the machine.
    bats --print-output-on-failure --jobs 8 tests/
    touch $out
  ''
