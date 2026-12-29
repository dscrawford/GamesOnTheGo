# LD_PRELOAD it for a recomp whose silent launcher has no skip of its own; see the .c.
{ pkgs }:
pkgs.runCommandCC "gotg-recomp-launcher-autostart" { buildInputs = [ pkgs.SDL2 ]; } ''
  mkdir -p $out/lib
  $CC -shared -fPIC -O2 -o $out/lib/libgotg-autostart.so ${./recomp-launcher-autostart.c} -ldl
''
