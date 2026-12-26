# Dragon Ball Z: Budokai Tenkaichi 3 on Tenkaichi3Decomp, the native port off its decomp, not PCSX2.
{ helpers, gotgPkgs, ... }:
helpers.tenkaichi3Port { emulator = gotgPkgs.tenkaichi3; }
