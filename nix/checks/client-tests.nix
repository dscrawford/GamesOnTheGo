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

  tools = with pkgs; [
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
  testEnv = {
    GOTG_BIN = pkgs.lib.getExe gotg;
    GOTG_PADS_MANIFESTS = pkgs.writeText "pads-manifests.json" (builtins.toJSON padsManifests);
    # play-anywhere.bats reads the script, which is outside the package.
    GOTG_PLAY_ANYWHERE = ../../src/client/play-anywhere.sh;
    # pads.bats holds ares to the controllers the overlay draws, outside the package too.
    GOTG_CONTROLLERS = ../../config/controllers;
    # stream.bats checks the stream host's units for ordering cycles against systemd's own targets.
    GOTG_SYSTEMD_ANALYZE = "${pkgs.systemd}/bin/systemd-analyze";
    GOTG_SYSTEMD_USER_UNITS = "${pkgs.systemd}/example/systemd/user";
  };
  # bats with what this check gives it, outside the build sandbox: CI's stress
  # gate runs a PR's changed tests with it many times over
  # (.github/scripts/bats-stress.sh).
  runner = pkgs.writeShellApplication {
    name = "gotg-bats";
    runtimeInputs = tools;
    text =
      pkgs.lib.concatStrings (
        pkgs.lib.mapAttrsToList (k: v: "export ${k}=${pkgs.lib.escapeShellArg "${v}"}\n") testEnv
      )
      + ''
        exec bats "$@"
      '';
  };

  # A CI runner per shard. Files are dealt heaviest first to the lightest
  # shard by seconds (durations.json; 2 s a test for a file not in it).
  shardCount = 5;
  lib = pkgs.lib;
  testsDir = ../../tests/client;
  durations = lib.importJSON (testsDir + "/durations.json");
  weigh =
    file:
    durations.${file}
      or (2 * builtins.length (lib.splitString "\n@test " (builtins.readFile (testsDir + "/${file}"))));
  files = lib.sort (a: b: weigh a > weigh b) (
    lib.filter (lib.hasSuffix ".bats") (lib.attrNames (builtins.readDir testsDir))
  );
  deal =
    shards: file:
    let
      lightest = lib.foldl (
        best: i: if (lib.elemAt shards i).weight < (lib.elemAt shards best).weight then i else best
      ) 0 (lib.range 0 (shardCount - 1));
    in
    lib.imap0 (
      i: shard:
      if i == lightest then
        {
          weight = shard.weight + weigh file;
          files = shard.files ++ [ file ];
        }
      else
        shard
    ) shards;
  dealt = lib.foldl deal (lib.genList (_: {
    weight = 0;
    files = [ ];
  }) shardCount) files;

  run =
    name: shardFiles:
    pkgs.runCommand name
      (
        {
          nativeBuildInputs = tools;
          passthru = { inherit padsManifests danstick-rs; };
        }
        // testEnv
      )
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
        # A hung test fails on its own instead of holding the job to its 45 minutes.
        export BATS_TEST_TIMEOUT=180
        bats --print-output-on-failure --jobs 8 ${lib.concatMapStringsSep " " (f: "tests/${f}") shardFiles}
        touch $out
      '';

  shards = lib.listToAttrs (
    lib.imap1 (i: shard: {
      name = "client-tests-${toString i}";
      value = run "check-client-tests-${toString i}" shard.files;
    }) dealt
  );

  # The only files that failed with a game's own files removed (ci-plan.sh
  # PORT_PATHS); a PR that moves nothing else of the client runs just these.
  portFiles = [
    "complete.bats"
    "configure.bats"
    "download.bats"
    "launcher.bats"
    "pads-golden.bats"
    "steam.bats"
    "steam-conventions.bats"
  ];
in
{
  inherit shards;
  ports = run "check-client-tests-ports" portFiles;
  # The whole suite, for a desk; CI builds the shards (ci-plan.sh ELSEWHERE).
  all =
    pkgs.linkFarm "check-client-tests" (lib.mapAttrsToList (name: path: { inherit name path; }) shards)
    // {
      inherit padsManifests danstick-rs runner;
    };
}
