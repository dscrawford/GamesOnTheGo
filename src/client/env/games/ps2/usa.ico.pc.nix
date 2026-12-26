# ICO (USA, SCUS-97113) on ico-pc, the native port off the ico decomp, not PCSX2.
{ helpers, gotgPkgs, ... }:
helpers.icoPcPort {
  emulator = gotgPkgs.ico-pc;
  archive = "ico-ntsc.o2r";
}
