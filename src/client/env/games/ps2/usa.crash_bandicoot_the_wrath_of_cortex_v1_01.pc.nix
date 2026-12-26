# The Wrath of Cortex on CrashWOC: NuWorld, the native port off its decomp, not PCSX2.
{ helpers, gotgPkgs, ... }:
helpers.crashwocPort { emulator = gotgPkgs.crashwoc; }
