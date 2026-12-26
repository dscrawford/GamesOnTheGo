# Burnout 3: Takedown on burnout3-native, the native port off its decomp, not PCSX2.
{ helpers, gotgPkgs, ... }:
helpers.burnout3Port { emulator = gotgPkgs.burnout3; }
