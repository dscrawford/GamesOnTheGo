# A GameCube disc with a mod copied into its sys/ and files/, rebuilt once and
# kept beside the game's saves; the download in ~/Games is never touched.
{ pkgs }:
{
  # `install` runs with $root at the extracted disc and must copy with
  # --no-preserve=mode: store files are read-only, so a later copy into them fails.
  moddedDisc =
    {
      gotgPkgs,
      cache,
      disc,
      install,
    }:
    {
      path = [
        pkgs.dolphin-emu # dolphin-tool: converts between disc formats
        gotgPkgs.pyisotools # extracts and rebuilds the disc itself
      ];
      preLaunch = ''
        modded="$state/${cache}"
        patched="$modded/${disc}.rvz"

        if [ ! -f "$patched" ]; then
          echo "first run: installing ${cache} into a copy of the game" >&2
          # An interrupted run can leave a tree that cannot be deleted: entries
          # copied from the store are read-only, and unlinking one needs write
          # permission on the directory holding it. Without this a single failed
          # first run wedges the environment for good, since every later launch
          # fails on the same rm.
          chmod -R u+w "$modded/build" 2>/dev/null || true
          rm -rf "$modded/build" "$modded/game.iso" "$modded/patched.iso"
          mkdir -p "$modded"

          # pyisotools reads a plain ISO, not the RVZ the library stores.
          dolphin-tool convert -f iso -i "$target" -o "$modded/game.iso"
          pyisotools "$modded/game.iso" E --dest "$modded/build"

          # It unpacks into a "root" directory beneath the destination.
          root="$modded/build/root"
          ${install}
          # Everything copied in came out of the store read-only.
          chmod -R u+w "$root"

          # pyisotools rather than wiimms-iso-tools: the latter rebuilt this
          # GameCube game as a *Wii* disc, partition wrapper and all, which
          # Dolphin loaded happily and the console then failed to boot. Both mod
          # READMEs name pyisotools as a supported rebuilder, and a rebuilt image
          # has been booted headless with OSREPORT logging on to watch Kuribo
          # name each module as it loads it — which is the only check that
          # actually distinguishes a working install from a plausible one.
          pyisotools "$root" B --dest "$modded/patched.iso"
          dolphin-tool convert -f rvz -b 131072 -c zstd -l 5 \
            -i "$modded/patched.iso" -o "$patched"
          rm -rf "$modded/build" "$modded/game.iso" "$modded/patched.iso"
        fi

        # Launch the patched copy instead of the download. The wrapper's
        # arguments are written in terms of $target, so redirecting it here is
        # all it takes.
        target="$patched"
      '';
    };
}
