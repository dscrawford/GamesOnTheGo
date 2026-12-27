# Star Fox 64 on Starship, Harbour Masters' native port of the decompilation.
# sf64.o2r is made from the US 1.1 ROM by Torch on first launch, not by the
# port's wizard, whose popups block a launch no keyboard can answer.
{
  pkgs,
  gotgPkgs,
  lib,
  helpers,
  ...
}:
let
  port = gotgPkgs.starship;
  share = "${port}/share/starship-sf64";
  archive = "sf64.o2r";
in
{
  emulator = port;
  bin = "starship-sf64";
  nativePort = true;
  controlDefaults = true;
  # As PaperBoat: SDL2's gamecontrollerdb knows no Deck clone.
  padIdentity = "xbox360";
  configurable = false;
  isolate = true;
  # Every QA run starts from empty state, so it waits out the first-run
  # extraction (about 150 s on four cores).
  qaBootWait = 180;
  args = [ ];
  path = [ pkgs.unzip ];

  preLaunch = ''
    export SHIP_HOME="$state/starship"
    mkdir -p "$SHIP_HOME"
    # Read from the working directory; relinked so a new port never runs old files.
    for f in starship.o2r config.yml assets gamecontrollerdb.txt; do
      ln -sfn "${share}/$f" "$SHIP_HOME/$f"
    done
    cd "$SHIP_HOME"

    ${helpers.lusSettings {
      file = ''"$SHIP_HOME/starship.cfg.json"'';
      # Unprefixed, as Starship's ImguiUI.cpp and Engine.cpp read them.
      unsaid = {
        gControlNav = 1;
        gSdlWindowedFullscreen = 1;
        gMatchRefreshRate = 1;
        gMSAAValue = 4;
      };
    }}

    # An archive from another port version can fail to load.
    starship_stamp="$SHIP_HOME/.gotg-archive-version"
    if [ "$(cat "$starship_stamp" 2>/dev/null)" != "${lib.getVersion port}" ]; then
      rm -f "$SHIP_HOME/${archive}"
    fi

    if [ ! -e "$SHIP_HOME/${archive}" ]; then
      echo "first run: extracting game assets from $target -- once" >&2
      starship_work="$state/.extract"
      rm -rf "$starship_work"
      mkdir -p "$starship_work/rom" "$starship_work/out"
      # This Torch takes only the ROM: config.yml and assets/ come from, and
      # sf64.o2r goes to, the directory it runs in.
      ln -s "${share}/config.yml" "${share}/assets" "$starship_work/out/"
      case "$target" in
        *.zip) unzip -q -o "$target" -d "$starship_work/rom" ;;
        *) cp "$target" "$starship_work/rom/" ;;
      esac
      starship_rom="$(find "$starship_work/rom" -iname '*.z64' | head -1)"
      [ -n "$starship_rom" ] || { echo "no .z64 in $target" >&2; exit 1; }
      (cd "$starship_work/out" && ${port}/bin/torch o2r "$starship_rom" >"$starship_work/torch.log" 2>&1) || {
        tail -20 "$starship_work/torch.log" >&2
        echo "could not extract Starship's assets from $target" >&2
        exit 1
      }
      mv -f "$starship_work/out/${archive}" "$SHIP_HOME/${archive}"
      printf '%s' "${lib.getVersion port}" >"$starship_stamp"
      rm -rf "$starship_work"
    fi
  '';

  # The archive is remade from the ROM anywhere, so it does not travel.
  # libultraship writes the cartridge's EEPROM to default.sav in the working directory.
  saves = [
    "starship/default.sav"
    "starship/starship.cfg.json"
  ];
  saveExcludes = [
    "starship/*.o2r"
    "starship/logs/**"
    "starship/mods/**"
    "starship/imgui.ini"
  ];
}
