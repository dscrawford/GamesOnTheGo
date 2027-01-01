# GTA VI's gotg.exe bundle, on Darner (docs/windows.md, "Darner"): sealed for
# real, with Darner's own fetches standing in for larp's DLLs and larp's save set.
{ pkgs, packages }:
let
  inherit (pkgs) lib;
  n = "env-xboxseries-world_grand_theft_auto_vi-darner";
  w = packages.${n}.gotgWindows;
  m = w.manifest;
  bundle = pkgs.callPackage ../windows/bundle.nix { } {
    name = "xboxseries.world.grand_theft_auto_vi.darner";
    fields = { };
    facet = w;
    launcher = packages.gotg-launch-windows;
  };
  linuxOnly = [
    "WINEPREFIX"
    "WINE_AUDIO_DRIVER"
    "WINEALSA_SPATIAL"
    "VKD3D_CONFIG"
    "PROTONPATH"
    "DARNER_LINUX_HOME"
    "DARNER_DLSS_PATH"
    "DARNER_FSR_PATH"
    "DARNER_DUALSENSE"
  ];
  failures = lib.runTests {
    testSupported = {
      expr = w.supported;
      expected = true;
    };
    testTools = {
      expr = map (t: "${t.name}:${t.kind}") m.tools;
      expected = [
        "darner:zip"
        "darner-dlss:script"
        "darner-fsr:script"
      ];
    };
    testFetches = {
      expr = map (t: [ t.exe ] ++ t.args) (lib.filter (t: t.kind == "script") m.tools);
      expected = [
        [
          "{tool:darner}/darner.exe"
          "get-dlss"
        ]
        [
          "{tool:darner}/darner.exe"
          "get-fsr"
        ]
      ];
    };
    testExe = {
      expr = [ m.exe ] ++ m.args;
      expected = [
        "{emulator}/darner.exe"
        "run"
        "{target}"
        "--execute"
      ];
    };
    testNoLinuxOnly = {
      expr = lib.filter (k: m.env ? ${k}) linuxOnly;
      expected = [ ];
    };
    testNoStorePath = {
      expr = lib.filter (v: lib.hasInfix "/nix/store" v) (lib.attrValues m.env);
      expected = [ ];
    };
    testNoCardLimit = {
      expr = m.env ? DARNER_CARD_BUDGET_MB;
      expected = false;
    };
    testSaves = {
      expr = {
        inherit (m) saves settings saves_of;
        data = m.env.DARNER_DATA_DIR;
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
    # The website's zip keeps to what a .cmd in the game's folder can say.
    testZipEnv = {
      expr = lib.filter (v: lib.hasInfix "{" v) (lib.attrValues w.download.env);
      expected = [ ];
    };
  };
in
if failures != [ ] then
  throw "windowsDarner: ${builtins.toJSON failures}"
else
  pkgs.runCommand "check-windows-darner" { } ''
    set -euo pipefail
    exe=${bundle}/gotg-xboxseries.world.grand_theft_auto_vi.darner.exe
    [ -s "$exe" ]
    # Only the zip tool travels; the fetches run on the player's machine.
    ls ${bundle}/tools | grep -qx 'darner-${packages.darner.version}-[0-9a-f]\{8\}\.zip'
    [ "$(ls ${bundle}/tools | wc -l)" = 1 ]
    # The spec sealed after gotg.exe names darner and no vodka.
    tail -c 200000 "$exe" | grep -aq '"exe":"{emulator}/darner.exe"'
    if tail -c 200000 "$exe" | grep -aqi vodka; then
      echo "vodka in GTA VI's spec" >&2
      exit 1
    fi
    touch $out
  ''
