# SafeHouse's Sly Cooper ports (pkgs/safehouse), as `.pc` variants of the PS2 games.
# The launcher's contract, without the launcher: cane-extractor unpacks the CHD
# into {state} once, then the game runs on --data-dir/--user-dir.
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
        "{state}/languages"
      ];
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

      args = [
        "--data-dir"
        "{state}/data"
        "--user-dir"
        "{state}/user"
      ]
      ++ languages;

      # Re-extracted when the port moves: a release may change the data format
      # and refuse the old folder ("re-extract your disc").
      preLaunch = ''
        stamp="$state/data/.gotg-safehouse"
        if [ "$(cat "$stamp" 2>/dev/null)" != ${emulator.version} ]; then
          echo "first run: extracting ${game} from $target (a few minutes, once per release)" >&2
          rm -rf "$state/data"
          mkdir -p "$state/data" "$state/languages"
          ${emulator}/bin/cane-extractor ${lib.optionalString (game != "sly1") "--game ${game}"} \
            --iso "$target" --output "$state/data" --non-interactive \
            ${lib.optionalString (game != "sly1") ''--languages-dir "$state/languages"''}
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
