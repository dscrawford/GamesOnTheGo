# Tekken Tag Tournament (USA v2.00) on the native port off TekkenTagDecomp, not PCSX2.
{ helpers, gotgPkgs, ... }:
helpers.tekkentagPort { emulator = gotgPkgs.tekkentag; }
