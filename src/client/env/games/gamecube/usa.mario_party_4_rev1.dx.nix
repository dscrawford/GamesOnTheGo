# Mario Party 4 with MP4DX on Dolphin — `gotg play usa.mario_party_4_rev1 dx`.
# Dolphin, not Party Board: the mod is PowerPC code in main.dol, which the port never runs.
{
  base,
  helpers,
  gotgPkgs,
  ...
}:

let
  disc = helpers.moddedDisc {
    inherit gotgPkgs;
    # Versioned, so a new release builds a new disc rather than keeping the old.
    cache = "mp4dx-${helpers.mario4Dx.version}";
    disc = "mario_party_4_dx";
    # patch.bat's install, verbatim: store/ over the extracted disc.
    install = ''
      cp -r --no-preserve=mode ${helpers.mario4Dx}/. "$root/"
    '';
  };
in
base
// {
  inherit (disc) path;
  # Past the first-run disc patch and the silent opening logos: 0-22 s of
  # silence on a desktop.
  qaBootWait = 30;
  preLaunch = base.preLaunch + disc.preLaunch;
}
