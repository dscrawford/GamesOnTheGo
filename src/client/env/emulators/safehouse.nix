# SafeHouse's Sly Cooper ports (pkgs/safehouse) as `.pc` PS2 variants: cane-extractor
# unpacks the CHD into {state}/assets (where QA links it from), then the game runs.
{ lib }:
{
  safehousePort =
    {
      emulator,
      # sly1, sly2 or sly3: cane-extractor's --game, and the binary's name.
      game,
    }:
    let
      bin = lib.toUpper (lib.substring 0 1 game) + lib.substring 1 (-1) game;
      # Sly 2 and 3 read their text from a languages folder the extractor fills.
      languages = lib.optionals (game != "sly1") [
        "--languages-dir"
        "{state}/assets/languages"
      ];
      # --no-export-textures is the converter's, not cane-extractor's: given
      # here it failed every Sly 2 unpack on its arguments.
      extractArgs = lib.optionalString (game != "sly1") (
        "--game ${game} --languages-dir \"$assets/languages\""
      );
      # Measured on a real disc; the others are not yet.
      size = lib.optionalString (game == "sly2") " and 4.7 GB";
    in
    {
      inherit emulator bin;
      nativePort = true;
      configurable = false;
      isolate = true;
      # PCSX2's, which a port has no use for.
      keys = null;
      padEmulator = null;
      saveStates = null;
      legacyPaths = [ ];

      # Its texture cache, else ~/.cache/SafeHouse: isolate moves only config and data.
      args = [
        "--data-dir"
        "{state}/assets/data"
        "--user-dir"
        "{state}/user"
        "--cache-dir"
        "{state}/assets/cache"
      ]
      ++ languages;

      # Re-extracted, never kept beside an old copy, when the port moves: a
      # release may change the format. The extractor stages and commits, so a
      # failed run leaves no tree; the stamp is written only after it.
      # Everything the unpack and the game say also goes to {state}/safehouse.log,
      # the last two launches kept: the one place to read when a launch fails.
      preLaunch = ''
        log="''${state:?}/safehouse.log"
        mkdir -p "$state"
        # A restart from the overlay execs the launcher again, its output
        # already going to this log: a second tee would stack on the first.
        if [ "''${GOTG_SAFEHOUSE_LOG:-}" != "$log" ]; then
          [ ! -e "$log" ] || mv -f "$log" "$log.1"
          exec > >(tee -a "$log") 2> >(tee -a "$log" >&2)
          export GOTG_SAFEHOUSE_LOG="$log"
        fi
        echo "gotg: $(date -u +%FT%TZ) ${game} on SafeHouse ${emulator.version}, disc $target" >&2
        assets="$state/assets"
        stamp="$assets/data/.gotg-safehouse"
        if [ "$(cat "$stamp" 2>/dev/null)" != ${emulator.version} ]; then
          echo "first run: unpacking ${game} from $target (a few minutes${size}, once per release)" >&2
          rm -rf "$assets"
          mkdir -p "$assets/data" "$assets/languages"
          # `gotg uninstall` removes a tree carrying this; saves never do.
          touch "$assets/.gotg-derived"
          if ! ${emulator}/bin/cane-extractor ${extractArgs} \
            --iso "$target" --output "$assets/data" --non-interactive; then
            rm -rf "$assets"
            echo "gotg: could not unpack ${game} (see the reason above); nothing was kept, the next launch tries again" >&2
            exit 1
          fi
          echo ${emulator.version} >"$stamp"
        fi
        mkdir -p "$state/user"
        # Where the launcher starts it: beside its own binary.
        cd ${emulator}/share/safehouse/bin
      '';

      saves = [
        "user/Saves/**"
        "user/Settings.ini"
      ];
      saveExcludes = [ "user/Mods/**" ];
    };
}
