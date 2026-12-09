# Xbox Series -- larp, a Windows program its own run.sh starts under Proton.
# {target} is the dump's directory; run.sh finds the executable in it.
{ gotgPkgs, helpers, ... }:
{
  emulator = gotgPkgs.larp;
  bin = "larp";
  isolate = true;
  # Settings are the F10 menu in the game.
  configurable = false;
  # The directory comes before any larp flag with a value: run.sh takes the
  # first bare word as the game.
  args = [
    "--no-tail"
    "{target}"
  ];
  env = {
    # Proton's prefix, the shader cache, the log and the saves, all in {state}.
    LARP_HOME = "{state}/larp";
    # The DLSS the release ships; run.sh looks only under LARP_HOME otherwise.
    LARP_LINUX_DLSS_DIR = "${gotgPkgs.larp}/share/larp/bin/dlss";
    # Pinned: run.sh otherwise takes whichever Proton Steam has installed.
    PROTONPATH = "${gotgPkgs.proton-ge.steamcompattool}";
  };
  saves = [ "larp/data/**" ];
  # A dump that travelled as rar volumes; one that arrived as its tree is
  # placed by the client with no recipe.
  recipes.scene_archive = [
    helpers.steps.verifySfv
    helpers.steps.unrarTree
    helpers.steps.placeTree
  ];
}
