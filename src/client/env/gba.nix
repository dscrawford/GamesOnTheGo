# Game Boy Advance — RetroArch with mGBA. ares is one launch away:
# alternatives/gba/ares.nix, and the save set stays in its files, under
# "Game Boy Advance" (mia's saveName for the medium). No legacy adoption:
# nobody has read that name off a real launch.
{ pkgs, helpers, ... }:
let
  base = helpers.retroarchPlatform {
    platform = "gba";
    core = pkgs.libretro.mgba;
    coreLib = "mgba_libretro.so";
    coreOptions = {
      mgba_use_bios = "ON";
      mgba_skip_bios = "ON";
    };
    library = "mGBA";
    remap = helpers.retroarchAresAB // helpers.retroarchStickDpad;
    aresSaves = {
      dir = "Game Boy Advance";
      format = "gba";
    };
  };
in
base
// {
  # The console's BIOS, placed by hand on the server as /Games/gba/bios.zip and
  # fetched on demand, never in the store. mGBA reads it unzipped by its
  # name in the system directory; without it mGBA falls back to its own.
  keys = {
    into = "bios";
    files = [ "bios.zip" ];
  };
  setup = base.setup + ''
    if [ -f "$state/bios/bios.zip" ] && [ ! -s "$state/system/gba_bios.bin" ]; then
      ${pkgs.python3}/bin/python3 -I -c '
    import sys, zipfile
    z = zipfile.ZipFile(sys.argv[1])
    m = [i for i in z.infolist() if i.file_size == 16384]
    m and open(sys.argv[2], "wb").write(z.read(m[0]))
    ' "$state/bios/bios.zip" "$state/system/gba_bios.bin" || echo "gotg: no GBA BIOS in bios.zip" >&2
    fi
  '';
  saveExcludes = [ "saves/*.bs[0-9]" ];
}
