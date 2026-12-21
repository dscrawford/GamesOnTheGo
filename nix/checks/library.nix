# gotg.lib.mkLibrary over the fixture catalog: what each game would launch,
# read from its spec without building it, and that asking for one game forces
# no other -- the fixture's Saturn game has no environment, and only
# forcing it may fail.
{ pkgs, flake }:
let
  inherit (pkgs) lib;
  args = {
    server = "https://gotg.example/";
    catalog = ../../tests/fixtures/catalog.json;
    library = ../../tests/fixtures;
  };
  library = flake.lib.mkLibrary args;
  # Reading the real apps builds what they exec -- gotg-ui is danstick, SDL3 and
  # two crates, ~15 min of CI -- so their scripts are made around stand-ins.
  stubbed = import ../library.nix {
    inherit lib;
    pkgsFor = _: pkgs;
    packagesFor = _: {
      gotg = "/gotg";
      gotg-ui = "/gotg-ui";
    };
    libraryLib = null;
    envDir = null;
  } args;
  games = library.legacyPackages.${pkgs.stdenv.hostPlatform.system};
  # The same games over two different clients: what a gotg-only commit is.
  withClient =
    name:
    (import ../../lib/library.nix {
      inherit lib;
      catalogLib = flake.lib.catalog;
    }).forSystem
      {
        inherit pkgs;
        inherit (args) server catalog;
        envs = lib.filterAttrs (n: _: lib.hasPrefix "env-" n) flake.packages.${pkgs.stdenv.hostPlatform.system};
        gotg = pkgs.writeTextDir "bin/gotg" name;
        envDir = ../../src/client/env;
      };
  clientA = withClient "a";
  clientB = withClient "b";
  apps = stubbed.apps.${pkgs.stdenv.hostPlatform.system};
  appText = name: builtins.readFile apps.${name}.program;
  spec = drv: drv.gotgSpec // { env = builtins.unsafeDiscardStringContext drv.gotgSpec.env; };
  forced = v: (builtins.tryEval (builtins.seq v.drvPath true)).success;
  failures = lib.runTests {
    testAGameLaunchesItsOwnEnvironment = {
      expr = (spec games.n64.usa.donkey_kong_64).attr;
      expected = "env-n64-usa_donkey_kong_64";
    };
    testItsEnvironmentIsTheFlakesBuild = {
      expr = (spec games.n64.usa.donkey_kong_64).env;
      expected = builtins.unsafeDiscardStringContext "${flake.packages.${pkgs.stdenv.hostPlatform.system}.env-n64-usa_donkey_kong_64
      }";
    };
    testTheServerIsTheLibrarysWithoutASlash = {
      expr = (spec games.n64.usa.donkey_kong_64).server;
      expected = "https://gotg.example";
    };
    testTheBytesAreWhereTheCatalogSays = {
      expr = (spec games.n64.usa.donkey_kong_64).files_urls;
      expected = [ "https://files.example" ];
    };
    testTheGameIsTheCatalogsEntry = {
      expr = (spec games.n64.usa.donkey_kong_64).game.files;
      expected =
        (builtins.head (builtins.fromJSON (builtins.readFile ../../tests/fixtures/catalog.json)).games)
        .files;
    };
    testAGameWithoutAFileRunsInItsPlatforms = {
      expr = (spec games.n64.usa.zelda).attr;
      expected = "env-n64";
    };
    testAVariantIsAnAttributeOfItsGame = {
      expr = with spec games.n64.usa.legend_of_zelda_ocarina_of_time_rev2.rando; [
        attr
        variant
      ];
      expected = [
        "env-n64-usa_legend_of_zelda_ocarina_of_time_rev2-rando"
        "rando"
      ];
    };
    testEmulateIsOfferedUnderAGameWithAFile = {
      expr = (spec games.n64.usa.donkey_kong_64.emulate).attr;
      expected = "env-n64";
    };
    # The platform's other emulator is a variant of every game on it: the
    # game's own environment's twin.
    testAnAlternativeEmulatorIsAVariantOfAPlainGame = {
      expr = (spec games.n64.usa.zelda.ares).attr;
      expected = "env-n64-ares";
    };
    testAnAlternativeEmulatorIsAVariantOfAGameWithAFile = {
      expr = (spec games.n64.usa.donkey_kong_64.ares).attr;
      expected = "env-n64-usa_donkey_kong_64-ares";
    };
    testEmulateIsNotOfferedWhereItChangesNothing = {
      expr = games.n64.usa.zelda ? emulate;
      expected = false;
    };
    testTheShortFormIsTheSameGame = {
      expr = (spec games.usa.donkey_kong_64).attr;
      expected = "env-n64-usa_donkey_kong_64";
    };
    testAnIdOnTwoPlatformsNeedsItsPlatform = {
      expr = [
        (games.usa ? tetris_2)
        (spec games.gb.usa.tetris_2).attr
        (spec games.nes.usa.tetris_2).attr
      ];
      expected = [
        false
        "env-gb"
        "env-nes"
      ];
    };
    testAGameWithNoEnvironmentFailsOnlyWhenRun = {
      expr = [
        (forced games.saturn.usa.nights_into_dreams)
        (forced games.n64.usa.donkey_kong_64)
      ];
      expected = [
        false
        true
      ];
    };
    testTheSpecFileIsTheOneTheGameCarries = {
      expr =
        lib.hasInfix (builtins.unsafeDiscardStringContext "${games.n64.usa.donkey_kong_64.gotgSpecFile}")
          (builtins.unsafeDiscardStringContext games.n64.usa.donkey_kong_64.drvAttrs.buildCommand or "");
      expected = true;
    };
    # One file that runs without Nix, for the ports store: the game, its
    # emulator and its variants each have one.
    testEveryOutputHasAPortableBuild = {
      expr = map (g: g.gotgPortable.name) [
        games.n64.usa.donkey_kong_64
        games.n64.usa.donkey_kong_64.emulate
        games.n64.usa.legend_of_zelda_ocarina_of_time_rev2.rando
      ];
      expected = [
        "gotg-portable-n64.usa.donkey_kong_64.run"
        "gotg-portable-n64.usa.donkey_kong_64.emulate.run"
        "gotg-portable-n64.usa.legend_of_zelda_ocarina_of_time_rev2.rando.run"
      ];
    };
    # A game's root under games/ finds its client at run time, so a commit
    # that moves only the client rebuilds no game; `nix run` keeps its own.
    testARootedGameDoesNotChangeWithTheClient = {
      expr = with clientA.n64.usa.donkey_kong_64; [
        (gotgRoot.drvPath == clientB.n64.usa.donkey_kong_64.gotgRoot.drvPath)
        (drvPath == clientB.n64.usa.donkey_kong_64.drvPath)
      ];
      expected = [
        true
        false
      ];
    };
    testARootedGameCarriesTheSameSpec = {
      expr =
        lib.hasInfix (builtins.unsafeDiscardStringContext "${games.n64.usa.donkey_kong_64.gotgSpecFile}")
          (builtins.unsafeDiscardStringContext games.n64.usa.donkey_kong_64.gotgRoot.drvAttrs.buildCommand or "");
      expected = true;
    };
    testARootedGameRunsTheSameProgram = {
      expr = games.n64.usa.donkey_kong_64.gotgRoot.meta.mainProgram;
      expected = "gotg-n64-usa-donkey_kong_64";
    };
    testNixRunFindsTheProgram = {
      expr = games.n64.usa.donkey_kong_64.meta.mainProgram;
      expected = "gotg-n64-usa-donkey_kong_64";
    };
    testNixSearchWalksPlatformsAndRegions = {
      expr = [
        (games.n64.recurseForDerivations or false)
        (games.n64.usa.recurseForDerivations or false)
        (games.usa.recurseForDerivations or false)
      ];
      expected = [
        true
        true
        true
      ];
    };
    # The apps a person runs from a library, each knowing the library.
    testTheLibrarysAppsAreThere = {
      expr = builtins.sort builtins.lessThan (
        builtins.attrNames library.apps.${pkgs.stdenv.hostPlatform.system}
      );
      expected = [
        "default"
        "login"
        "steam"
        "ui"
        "update"
      ];
    };
    testTheLibrarysAppsKnowTheLibrary = {
      expr = lib.all (name: lib.hasInfix "GOTG_LIBRARY_DEFAULT" (appText name)) [
        "ui"
        "steam"
        "update"
        "login"
      ];
      expected = true;
    };
    testLoginKnowsTheServer = {
      expr = lib.hasInfix "login --server https://gotg.example/ " (appText "login");
      expected = true;
    };
    testTheCatalogIsBuildable = {
      expr = lib.isDerivation library.packages.${pkgs.stdenv.hostPlatform.system}.catalog;
      expected = true;
    };
  };
in
if failures == [ ] then
  pkgs.runCommand "check-library" { } "touch $out"
else
  throw "gotg.lib.mkLibrary: ${builtins.toJSON failures}"
