# The checks, one substantial one per file. They had grown to two thirds of
# flake.nix, which meant every one of them was read past to reach the next.
#
# What stays here is only what a check is *made of*: the packages it asserts
# about, and the Python set it borrows a venv from. A check that is nothing but
# "this package builds" stays here too, since a file would be longer than it.
{
  pkgs,
  packages,
  py,
  flake,
}:

let
  clientTests = import ./client-tests.nix {
    inherit pkgs packages;
    danstickPkgs = flake.inputs.danstick.packages.${pkgs.stdenv.hostPlatform.system};
  };
in
clientTests.shards
// {
  importer = packages.gotg-importer;
  art-warm = packages.gotg-art-warm;

  # Building the wrapper runs no tests (unlike the old buildPythonApplication
  # checkPhase); python-tests is the gate.
  proxy = packages.gotg-proxy;

  client = packages.gotg;

  python-tests = import ./python-tests.nix { inherit pkgs py; };
  shellcheck = import ./shellcheck.nix { inherit pkgs; };
  client-tests = clientTests.all;
  client-tests-ports = clientTests.ports;
  recipes = import ./recipes.nix { inherit pkgs packages; };
  switchContent = import ./switch-content.nix { inherit pkgs; };
  melondsConfig = import ./melonds-config.nix { inherit pkgs; };
  retroarchN64Pads = import ./retroarch-n64-pads.nix { inherit pkgs; };
  retroarchN64Options = import ./retroarch-n64-options.nix { inherit pkgs; };
  n64Srm = import ./n64-srm.nix { inherit pkgs; };
  n64PortPads = import ./n64-port-pads.nix { inherit pkgs; };
  dkrrControls = import ./dkr-r-controls.nix { inherit pkgs; };
  cemuKeys = import ./cemu-keys.nix { inherit pkgs; };
  darnerPcControls = import ./darner-pc-controls.nix { inherit pkgs; };
  xboxseriesProton = import ./xboxseries-proton.nix { inherit pkgs; };
  darnerGpuVendor = import ./darner-gpu-vendor.nix { inherit pkgs; };
  pengvin-prelaunch = import ./pengvin-prelaunch.nix { inherit pkgs; };
  pengvin = import ./pengvin.nix { inherit pkgs packages; };
  vodka-continued = import ./vodka-continued.nix { inherit pkgs packages; };
  recompQuit = import ./recomp-quit.nix { inherit pkgs; };
  n64LiveSaves = import ./n64-live-saves.nix { inherit pkgs packages; };
  n64AresTwin = import ./n64-ares-twin.nix { inherit pkgs packages; };
  aresSrm = import ./ares-srm.nix { inherit pkgs; };
  retroarchAresSaves = import ./retroarch-ares-saves.nix { inherit pkgs packages; };
  threedsCia = import ./threeds-cia.nix { inherit pkgs; };
  platforms = import ./platforms.nix { inherit pkgs py; };
  environments = import ./environments.nix { inherit pkgs packages; };
  catalog = import ./catalog.nix { inherit pkgs; };
  resolver = import ./resolver.nix { inherit pkgs; };
  library = import ./library.nix { inherit pkgs flake; };
  hmModule = import ./hm-module.nix { inherit pkgs flake; };
  fullscreen = import ./fullscreen.nix { inherit pkgs; };
  overlay-software = import ./overlay-software.nix { inherit pkgs packages; };
  overlay-placement = import ./overlay-placement.nix { inherit pkgs packages; };
  aresSystem = import ./ares-system.nix { inherit pkgs; };
  aresMachine = import ./ares-machine.nix { inherit pkgs packages; };
  retroarchConfig = import ./retroarch-config.nix { inherit pkgs packages; };
  gbaStickDpad = import ./gba-stick-dpad.nix { inherit pkgs packages; };
  # Full tier only (docs/ci-flow.md): built on promotion to master, not per PR.
  inheritsPlatform = pkgs.lib.addMetaAttrs { ciTier = "full"; } (
    import ./inherits-platform.nix { inherit pkgs packages; }
  );
  marioPartyCombo = import ./mario-party-combo.nix { inherit pkgs packages; };
  marioParty4Pc = import ./mario-party-4-pc.nix { inherit pkgs packages; };
  dusklight = import ./dusklight.nix { inherit pkgs packages; };
  feporRecomp = import ./fepor-recomp.nix { inherit pkgs packages; };
  sa2bRecompiled = import ./sa2b-recompiled.nix { inherit pkgs packages; };
  redthree = import ./redthree.nix { inherit pkgs packages; };
  dkrR = import ./dkr-r.nix { inherit pkgs packages; };
  rocketR = import ./rocket-r.nix { inherit pkgs packages; };
  projectMidas = import ./project-midas.nix { inherit pkgs packages; };
  starFoxAdventuresPc = import ./star-fox-adventures-pc.nix { inherit pkgs packages; };
  marioPartyTrinity = import ./mario-party-trinity.nix { inherit pkgs packages; };
  banjoRecomp = import ./banjo-recomp.nix { inherit pkgs packages; };
  spaghettikart = import ./spaghettikart.nix { inherit pkgs packages; };
  bm64Recomp = import ./bm64-recomp.nix { inherit pkgs packages; };
  bmheroRecomp = import ./bmhero-recomp.nix { inherit pkgs packages; };
  bm64u2Recomp = import ./bm64u2-recomp.nix { inherit pkgs packages; };
  soteRecomp = import ./sote-recomp.nix { inherit pkgs packages; };
  megaman64Recomp = import ./megaman64-recomp.nix { inherit pkgs packages; };
  hybridheavenRecomp = import ./hybridheaven-recomp.nix { inherit pkgs packages; };
  banjotooieRecomp = import ./banjotooie-recomp.nix { inherit pkgs packages; };
  conkerRecomp = import ./conker-recomp.nix { inherit pkgs packages; };
  halberd = import ./halberd.nix { inherit pkgs packages; };
  fzeroxRecomp = import ./fzerox-recomp.nix { inherit pkgs packages; };
  mariogolfRecomp = import ./mariogolf-recomp.nix { inherit pkgs packages; };
  excitebike64Recomp = import ./excitebike64-recomp.nix { inherit pkgs packages; };
  rayman2Recomp = import ./rayman2-recomp.nix { inherit pkgs packages; };
  dinotale = import ./dinotale.nix { inherit pkgs packages; };
  jetforcegeminiRecomp = import ./jetforcegemini-recomp.nix { inherit pkgs packages; };
  snowboardkidsRecomp = import ./snowboardkids-recomp.nix { inherit pkgs packages; };
  sm64Coop = import ./sm64-coop.nix { inherit pkgs; };
  wwhdCoop = import ./wwhd-coop.nix { inherit pkgs; };
  acgcMpCoop = import ./acgc-mp-coop.nix { inherit pkgs; };
  ootCoop = import ./oot-coop.nix { inherit pkgs; };
  prelaunchProbe = import ./prelaunch-probe.nix { inherit pkgs; };
  safehousePrelaunch = import ./safehouse-prelaunch.nix { inherit pkgs; };
  rampagerePrelaunch = import ./rampagere-prelaunch.nix { inherit pkgs packages; };
  papercutPrelaunch = import ./papercut-prelaunch.nix { inherit pkgs packages; };
  mkddNxPrelaunch = import ./mkdd-nx-prelaunch.nix { inherit pkgs packages; };
  bluewakePrelaunch = import ./bluewake-prelaunch.nix { inherit pkgs packages; };
  wwhdPrelaunch = import ./wwhd-prelaunch.nix { inherit pkgs; };
  savagewindPrelaunch = import ./savagewind-prelaunch.nix { inherit pkgs; };
  ultratearsPrelaunch = import ./ultratears-prelaunch.nix { inherit pkgs; };
  wwhdControls = import ./wwhd-controls.nix { inherit pkgs; };
  wwhdShaders = import ./wwhd-shaders.nix { inherit pkgs; };
  launcherStarting = import ./launcher-starting.nix { inherit pkgs; };
  icoPcPrelaunch = import ./ico-pc-prelaunch.nix { inherit pkgs packages; };
  burnout3Prelaunch = import ./burnout3-prelaunch.nix { inherit pkgs packages; };
  tekkentagPrelaunch = import ./tekkentag-prelaunch.nix { inherit pkgs packages; };
  pikmin2Prelaunch = import ./pikmin2-prelaunch.nix {
    inherit pkgs;
    port = packages.open-nectar;
  };
  crashwocPrelaunch = import ./crashwoc-prelaunch.nix { inherit pkgs packages; };
  strikersPrelaunch = import ./strikers-prelaunch.nix { inherit pkgs packages; };
  fzeroGxPcPrelaunch = import ./fzero-gx-pc-prelaunch.nix { inherit pkgs packages; };
  sfaRecompPrelaunch = import ./sfa-recomp-prelaunch.nix { inherit pkgs packages; };
  tssmPrelaunch = import ./tssm-prelaunch.nix { inherit pkgs packages; };
  colosseumPrelaunch = import ./colosseum-prelaunch.nix { inherit pkgs packages; };
  lmrecompPrelaunch = import ./lmrecomp-prelaunch.nix { inherit pkgs packages; };
  smsPrelaunch = import ./sms-prelaunch.nix { inherit pkgs; };
  smsControls = import ./sms-controls.nix { inherit pkgs; };
  openracPrelaunch = import ./openrac-prelaunch.nix { inherit pkgs packages; };
  opengoalPrelaunch = import ./opengoal-prelaunch.nix { inherit pkgs packages; };
  tenkaichi3Prelaunch = import ./tenkaichi3-prelaunch.nix { inherit pkgs packages; };
  mikupanPrelaunch = import ./mikupan-prelaunch.nix { inherit pkgs packages; };
  orpheusPrelaunch = import ./orpheus-prelaunch.nix { inherit pkgs packages; };
  pickerArt = import ./picker-art.nix { inherit pkgs packages; };
  rust = import ./rust.nix {
    inherit pkgs;
    inherit (flake.inputs) crane;
  };
  ruff = import ./ruff.nix { inherit pkgs; };
  web-e2e = import ./web-e2e.nix { inherit pkgs packages; };
  test-waits = import ./test-waits.nix { inherit pkgs; };
  ci-scripts = import ./ci-scripts.nix { inherit pkgs; };
  qa-pad = import ./qa-pad.nix { inherit pkgs packages; };
  stream-session = import ./stream-session.nix { inherit pkgs; };
  stream-host = import ./stream-host.nix { inherit pkgs; };
  settings-gamescope = import ./settings-gamescope.nix { inherit pkgs packages; };
  settings-aspect = import ./settings-aspect.nix { inherit pkgs packages; };
  settings-retroarch = import ./settings-retroarch.nix { inherit pkgs packages; };
  settings-dolphin = import ./settings-dolphin.nix { inherit pkgs packages; };
  settings-pcsx2 = import ./settings-pcsx2.nix { inherit pkgs packages; };
  settings-melonds = import ./settings-melonds.nix { inherit pkgs packages; };
  settings-ryujinx = import ./settings-ryujinx.nix { inherit pkgs packages; };
  settings-stream = import ./settings-stream.nix { inherit pkgs packages; };
  rustSaves = import ./rust-saves.nix { inherit pkgs packages; };
  windowsFacet = import ./windows-facet.nix { inherit pkgs; };
  windowsPlatforms = import ./windows-platforms.nix { inherit pkgs packages; };
  windowsDolphin = import ./windows-dolphin.nix { inherit pkgs packages; };
  windowsDarner = import ./windows-darner.nix { inherit pkgs packages; };
  windowsHarkinian = import ./windows-harkinian.nix { inherit pkgs packages; };
  windowsLauncher = import ./windows-launcher.nix { inherit pkgs packages; };
  windowsBundle = import ./windows-bundle.nix { inherit pkgs packages flake; };
  windowsRuntimes = import ./windows-runtimes.nix { inherit pkgs packages; };
}
