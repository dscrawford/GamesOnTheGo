# Dolphin master for the FSA split only: it plays each GBA as its own stream
# (GBA audio routing, 2026-09-20), so SplitScreenWrapper can play a sound all
# the players hear once. Drop once nixpkgs' dolphin-emu is past 2609.
{ dolphin-emu, fetchFromGitHub }:

let
  # Master clones mGBA at configure time (Externals/mGBA, FetchContent),
  # which a sandboxed build cannot; this is the revision it names.
  mgba = fetchFromGitHub {
    owner = "mgba-emu";
    repo = "mgba";
    rev = "0b40863f64d0940f333fa1c638e75f86f8a26a33";
    hash = "sha256-ZyeLpAXFDGhuAd55hOZSEdaBEI3yuuJgUwgqVS7YkdA=";
  };
in
dolphin-emu.overrideAttrs (prev: {
  version = "2609-unstable-2026-12-19";
  __intentionallyOverridingVersion = true;
  src = fetchFromGitHub rec {
    owner = "dolphin-emu";
    repo = "dolphin";
    rev = "ff4754bc25541bc47513dd09823c6aee5bc133ac";
    hash = "sha256-0vzE3YsTLd3TdJSmo5+xlylH7om0T76ODSAOD6P3lbQ=";
    fetchSubmodules = true;
    # Not leaveDotGit, as nixpkgs has: that clones every submodule's full
    # history and repacks it on the device, just to read back this rev.
    postFetch = "echo ${rev} >$out/COMMIT";
  };
  # FetchContent copies into the build tree, so a read-only store path is fine.
  cmakeFlags = prev.cmakeFlags ++ [ "-DFETCHCONTENT_SOURCE_DIR_MGBA=${mgba}" ];
})
