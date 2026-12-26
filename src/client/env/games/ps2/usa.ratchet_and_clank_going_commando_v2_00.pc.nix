# Going Commando (USA v2.00 Greatest Hits, SCUS-97268) on OpenRAC, the native port off rac2-decomp, not PCSX2.
{ helpers, gotgPkgs, ... }:
helpers.openracPort {
  emulator = gotgPkgs.openrac;
  game = "rac2";
  disc = "ntsc2";
}
// {
  # Its save prompt takes only Circle, which QA's plain mash never presses.
  qaMashButtons = [ "b" ];
}
