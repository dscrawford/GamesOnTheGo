# GTA VI's Windows facet (docs/windows.md, "vodka").
{ pkgs, packages }:
let
  inherit (pkgs) lib;
  n = "env-xboxseries-world_grand_theft_auto_vi-vodka";
  w = packages.${n}.gotgWindows;
  m = w.manifest;
  wine = [
    "WINEPREFIX"
    "WINE_AUDIO_DRIVER"
    "WINEALSA_SPATIAL"
    "VKD3D_CONFIG"
    "LARP_TITLE_WATCHDOG"
    "LARP_HOME"
    "LARP_LINUX_DATA"
    "LARP_LINUX_CACHE"
    "PROTONPATH"
  ];
  failures = lib.runTests {
    testSupported = {
      expr = w.supported;
      expected = true;
    };
    testTools = {
      expr = map (t: "${t.name}:${t.kind}") m.tools;
      expected = [
        "vodka:zip"
        "vodka-runtimes:script"
        "vodka-play:view"
        "unrar:zip"
      ];
    };
    testExe = {
      expr = m.exe;
      expected = "{tool:vodka-play}/vodka.exe";
    };
    testNoWine = {
      expr = lib.filter (k: m.env ? ${k}) wine;
      expected = [ ];
    };
    testNoStorePath = {
      expr = lib.filter (v: lib.hasInfix "/nix/store" v) (lib.attrValues m.env);
      expected = [ ];
    };
    testDlssFrameGeneration = {
      expr = {
        inherit (m.env) LARP_FRAME_GENERATOR LARP_UPSCALER LARP_MFG_UNLOCKER;
      };
      expected = {
        LARP_FRAME_GENERATOR = "dlss";
        LARP_UPSCALER = "dlss";
        LARP_MFG_UNLOCKER = "{tool:vodka-play}/mfg/MFGUnlocker.dll";
      };
    };
    testLinuxChoicesKept = {
      expr = {
        inherit (m.env)
          LARP_RESOLUTION
          LARP_FRAME_RATE
          LARP_FRAME_GENERATION
          LARP_REFLEX
          LARP_TEXTURE_DETAIL
          LARP_ASYNC_COMPUTE
          LARP_ONE_QUEUE
          ;
      };
      expected = {
        LARP_RESOLUTION = "3440x1440";
        LARP_FRAME_RATE = "60";
        LARP_FRAME_GENERATION = "2x";
        LARP_REFLEX = "boost";
        LARP_TEXTURE_DETAIL = "2 levels down";
        LARP_ASYNC_COMPUTE = "0";
        LARP_ONE_QUEUE = "1";
      };
    };
    testSaves = {
      expr = {
        inherit (m) saves settings saves_of;
        data = m.env.LARP_DATA_DIR;
      };
      expected = {
        saves = [ "larp/data/*/saves/**" ];
        settings = [
          "larp/data/settings.ini"
          "larp/data/larp/bindings.ini"
        ];
        saves_of = "env-xboxseries-world_grand_theft_auto_vi-larp";
        data = "{saves}/larp/data";
      };
    };
  };
in
pkgs.runCommand "check-windows-vodka" { } (
  if failures == [ ] then
    "touch $out"
  else
    throw "windowsVodka: ${builtins.toJSON failures}"
)
