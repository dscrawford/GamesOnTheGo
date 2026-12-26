# OpenRAC's Ratchet & Clank ports (pkgs/openrac) as `.pc` PS2 variants: the launcher's
# setup steps (its launcher/actions.json) run once into {state}/assets, then the game.
{ pkgs, lib }:
{
  openracPort =
    {
      emulator,
      # rac1 or rac2: the extractor's --game.
      game,
      # The disc the program is built for, as upstream names it (ntsc, ntsc2...).
      disc,
      chdman ? "${pkgs.mame-tools}/bin/chdman",
    }:
    let
      bin = "openrac-${game}-${disc}";
      levels = "{state}/assets/data/port/${disc}";
      # Upstream gates Ratchet & Clank's Play on this check, not Going Commando's.
      checkLevels = lib.optionalString (game == "rac1")
        "&& ${emulator}/bin/${bin} --data \"$data\" --levels \"$data/port/${disc}\" --check-levels";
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

      # Cards and settings named, else they land in $XDG_DATA_HOME/openrac with its logs.
      args = [
        "--data"
        "{state}/assets/data"
        "--window"
        "--levels"
        levels
        "--cards"
        "{state}/cards"
        "--settings"
        "{state}/settings.ini"
      ];

      # Re-extracted when the port moves, whose level format moves with it. The
      # extractor reads only an ISO, so the CHD is unpacked beside it for the run.
      preLaunch = ''
        assets="''${state:?}/assets"
        data="$assets/data"
        stamp="$assets/.gotg-openrac"
        if [ "$(cat "$stamp" 2>/dev/null)" != ${emulator.version} ]; then
          echo "first run: unpacking ${game} from $target (a few minutes and several GB, once per release)" >&2
          rm -rf "''${assets:?}"
          mkdir -p "$data"
          # `gotg uninstall` removes a tree carrying this; cards and settings live outside it.
          touch "$assets/.gotg-derived"
          iso="$target"
          case "$target" in
            *.chd | *.CHD) iso="$assets/disc.iso" ;;
          esac
          if ! { { [ "$iso" = "$target" ] || ${chdman} extractdvd -i "$target" -o "$iso"; } \
            && ${emulator}/bin/openrac-disc-files "$iso" --game ${game} --extract --validate \
              --link-image --proj-path "$data" \
            && ${emulator}/bin/openrac-extract port "$iso" "$data/port/${disc}" --anywhere --replace \
            ${checkLevels}; }; then
            rm -rf "''${assets:?}"
            echo "gotg: could not unpack ${game} (see the reason above); nothing was kept, the next launch tries again" >&2
            exit 1
          fi
          # The game reads the files and sectors.tsv, never the image (upstream's port README).
          rm -f "$assets/disc.iso" "$data/iso_data/${game}/disc.iso"
          echo ${emulator.version} >"$stamp"
        fi
        mkdir -p "$state/cards"
        # Where the launcher starts it.
        cd "$data"
      '';

      saves = [
        "cards/**"
        "settings.ini"
      ];
    };
}
