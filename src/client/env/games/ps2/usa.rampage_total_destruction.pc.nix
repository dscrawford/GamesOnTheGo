# Rampage: Total Destruction on RampageRE, the native port off the PS2 game, not PCSX2.
{ helpers, gotgPkgs, ... }:
helpers.rampagerePort { emulator = gotgPkgs.rampagere; }
