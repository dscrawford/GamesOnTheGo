# Jak and Daxter: The Precursor Legacy on OpenGOAL, the native port off the jak-project decompilation, not PCSX2.
{ helpers, gotgPkgs, ... }:
helpers.opengoalPort {
  emulator = gotgPkgs.opengoal;
  game = "jak1";
}
