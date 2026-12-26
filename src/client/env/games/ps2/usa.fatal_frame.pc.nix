# Fatal Frame on MikuPan, the native port off the Himuro decomp, not PCSX2.
{ helpers, gotgPkgs, ... }:
helpers.mikupanPort { emulator = gotgPkgs.mikupan; }
