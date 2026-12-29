# Persona 3 FES on Orpheus, the native port off p3fes-decomp, not PCSX2. Early upstream.
{ helpers, gotgPkgs, ... }:
helpers.orpheusPort { emulator = gotgPkgs.orpheus; }
