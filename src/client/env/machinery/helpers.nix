# Shared shapes for environments, handed to every platform and game file as
# `helpers`. Anything here is a pattern more than one game needs; a setting only
# one game wants belongs in that game's file.
#
# The shapes themselves live one per file, under emulators/ and mods/. This is
# the seam they are handed across, and nothing but composition happens here —
# so a platform file still says `helpers.aresPlatform` and does not care that
# it moved.
{ pkgs, lib }:

let
  # The step vocabulary recipes compose from; see steps.nix for the contract.
  steps = import ./steps.nix { inherit pkgs; };

  # A scene release, client-side: verify the sfv when one exists, unrar the
  # volume set, keep the largest extracted file as the game. What execute.py
  # used to do on the server, now once per machine on first install.
  sceneArchiveRecipe = {
    scene_archive = [
      steps.verifySfv
      steps.unrar
      steps.pickLargest
      steps.keepExtension
    ];
  };

  # A single file plus whatever the catalog attached beside it, installed as
  # <id>/<id>.<ext> with the extras flattened under extras/. `keep` is the
  # globs that count as an extra (see steps.collectExtrasOf). Only the two
  # handlers a plain file can arrive by: a game with no extras never reaches
  # the recipe and stays a plain file (download.sh, game_has_extras).
  bundleRecipe = keep: {
    single_file = [
      steps.pickBase
      (steps.collectExtrasOf keep)
      steps.placeBundle
    ];
    # Releases that arrived after the game was installed: the raw directory
    # holds only the new extras/<release>/ entries, and the destination is
    # the bundle they join.
    extras = [
      (steps.collectExtrasOf keep)
      steps.mergeExtras
    ];
  };

  # A Switch release plus whatever updates and DLC the catalog attached,
  # unpacked beside it and installed as one directory Ryujinx is pointed at.
  # Three handlers for the three ways a base arrives: rar set, 7z, loose file.
  switchRecipe = {
    scene_archive = [
      steps.verifySfv
      steps.unrar
      steps.pickLargest
      steps.collectExtras
      steps.placeBundle
    ];
    single_archive = [
      steps.extract7z
      steps.pickLargest
      steps.collectExtras
      steps.placeBundle
    ];
  }
  // bundleRecipe [
    "*.nsp"
    "*.xci"
  ];

  # A disc image that travelled as a 7z: extract, convert to the RVZ the
  # emulator wants, keep nothing else. Space cost is transient (staging holds
  # the raw image); the refined artifact is deterministic, so the raw members
  # are the client's to delete afterwards.
  discArchiveRecipe = {
    single_archive = [
      steps.extract7z
      steps.pickLargest
      steps.convertRvz
    ];
  };

  # That disc as <id>/<id>.rvz with the catalog's extras beside it (a texture
  # pack for a port that reads the RVZ), installed or topped up like a bundle.
  discBundleRecipe = keep: {
    single_archive = discArchiveRecipe.single_archive ++ [
      (steps.collectExtrasOf keep)
      steps.placeBundle
    ];
    inherit (bundleRecipe keep) extras;
  };

  # The same for a PlayStation 2 disc, kept as CHD rather than RVZ.
  chdArchiveRecipe = {
    single_archive = [
      steps.extract7z
      steps.convertChd
    ];
  };

  # The emulators' Windows builds, for the facets (docs/windows.md). Only in
  # passthru, so nothing here reaches a Linux derivation.
  windowsEmulators = import ../../../../nix/windows/emulators { inherit pkgs; };

  # How a game is launched, one emulator per file.
  emulators = [
    (import ../emulators/ares.nix { inherit pkgs lib windowsEmulators; })
    (import ../emulators/retroarch.nix { inherit pkgs lib; })
    (import ../emulators/dolphin.nix { inherit pkgs lib discArchiveRecipe; })
    (import ../emulators/ryujinx.nix { inherit pkgs lib; })
    (import ../emulators/melonds.nix { inherit pkgs lib; })
    (import ../emulators/harkinian.nix { inherit pkgs lib steps; })
    (import ../emulators/recomp-port.nix { inherit pkgs steps; })
    (import ../emulators/safehouse.nix { inherit lib; })
    (import ../emulators/rampagere.nix { inherit pkgs; })
    (import ../emulators/ico-pc.nix { inherit pkgs; })
    (import ../emulators/burnout3.nix { inherit pkgs; })
    (import ../emulators/tekkentag.nix { inherit pkgs; })
    (import ../emulators/crashwoc.nix { inherit pkgs; })
    (import ../emulators/openrac.nix { inherit pkgs lib; })
    (import ../emulators/opengoal.nix { inherit pkgs lib; })
    (import ../emulators/tenkaichi3.nix { inherit pkgs; })
    (import ../emulators/mikupan.nix { inherit pkgs; })
    (import ../emulators/orpheus.nix { inherit pkgs; })
  ];

  # What a mod does to one game's own files, one game per file.
  mods = [
    (import ../mods/modded-disc.nix { inherit pkgs; })
    (import ../mods/sunshine.nix { inherit pkgs; })
    (import ../mods/mario-party-4-dx.nix { inherit pkgs; })
    (import ../mods/luigis-mansion-2.nix { inherit pkgs; })
    (import ../mods/totk-ultracam.nix { inherit pkgs lib; })
    (import ../mods/botw-ultracam.nix { inherit pkgs lib; })
    (import ../mods/skyward-sword.nix { inherit pkgs lib; })
    (import ../mods/four-swords-split.nix { inherit pkgs lib; })
    (import ../mods/sm64-coop-split.nix { inherit pkgs lib; })
    (import ../mods/wwhd-coop-split.nix { inherit pkgs lib; })
    (import ../mods/acgc-mp-split.nix { inherit pkgs lib; })
    (import ../mods/ac-hd-pack.nix { })
    (import ../mods/oot-coop-split.nix { inherit pkgs lib; })
    (import ../mods/coop-variant.nix { })
    (import ../mods/kirby-forgotten-land.nix { inherit pkgs lib; })
    (import ../mods/paper-mario-ttyd.nix { inherit pkgs lib; })
    (import ../mods/super-mario-rpg.nix { inherit pkgs lib; })
  ];

in
{
  inherit
    steps
    windowsEmulators
    sceneArchiveRecipe
    discArchiveRecipe
    discBundleRecipe
    chdArchiveRecipe
    switchRecipe
    bundleRecipe
    ;
}
// lib.foldl' (a: b: a // b) { } (emulators ++ mods)
