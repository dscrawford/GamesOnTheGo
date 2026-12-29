# Ratchet & Clank (USA, SCUS-97199 v1.00) on OpenRAC, the native port off the Lombyte decomp, not PCSX2.
{ helpers, gotgPkgs, ... }:
helpers.openracPort {
  emulator = gotgPkgs.openrac;
  game = "rac1";
  disc = "ntsc";
}
// {
  # Its save prompt takes only Circle, which QA's plain mash never presses.
  qaMashButtons = [ "b" ];
}
