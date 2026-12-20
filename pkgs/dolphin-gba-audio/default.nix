# Dolphin from master, for the Four Swords Adventures split screen only.
#
# Four GBAs in one Dolphin were mixed into one stream, so a sound all four
# players heard came out four times as loud. Master can play each GBA on its
# own output ("Integrated GBA Audio Routing", 0e6e00b, 2026-09-20), which is
# what lets SplitScreenWrapper hear the players apart and play a shared sound
# once. 2609 predates it; drop this once nixpkgs' dolphin-emu has it.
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
  src = fetchFromGitHub {
    owner = "dolphin-emu";
    repo = "dolphin";
    rev = "ff4754bc25541bc47513dd09823c6aee5bc133ac";
    hash = "sha256-0vzE3YsTLd3TdJSmo5+xlylH7om0T76ODSAOD6P3lbQ=";
    fetchSubmodules = true;
    leaveDotGit = true;
    postFetch = ''
      pushd $out
      git rev-parse HEAD 2>/dev/null >$out/COMMIT
      find $out -name .git -print0 | xargs -0 rm -rf
      popd
    '';
  };
  # FetchContent copies into the build tree, so a read-only store path is fine.
  cmakeFlags = prev.cmakeFlags ++ [ "-DFETCHCONTENT_SOURCE_DIR_MGBA=${mgba}" ];
})
