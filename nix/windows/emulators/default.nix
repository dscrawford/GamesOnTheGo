# Every emulator or port's Windows build, by name: what a Windows facet's
# `emulator` points at (docs/windows.md). One line per file beside this one;
# each is exposed as the flake package windows-<name> (nix/packages.nix).
{ pkgs }:
let
  inherit (pkgs) callPackage lib;
  # Its name is its tool's in gotg.exe's store (tools\<name>-<version>-<hash>\).
  named = lib.mapAttrs (
    toolName: drv: drv.overrideAttrs (old: { passthru = (old.passthru or { }) // { inherit toolName; }; })
  );
in
named {
  ares = callPackage ./ares.nix { };
  dolphin = callPackage ./dolphin.nix { };
  shipwright = callPackage ./shipwright.nix { };
  "2ship" = callPackage ./2ship.nix { };
  battleship = callPackage ./battleship.nix { };
  vodka = callPackage ./vodka.nix { };
  unrar = callPackage ./unrar.nix { };
  darner = callPackage ./darner.nix { };
}
