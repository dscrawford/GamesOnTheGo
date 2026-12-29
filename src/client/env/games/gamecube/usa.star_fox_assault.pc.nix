# Star Fox: Assault on sfa-recomp, a static recompilation of the GameCube code
# (GX on OpenGL, SDL2 pads and audio), not Dolphin. It reads only an ISO, so
# the first launch converts the disc; its user/ folder is the working directory.
{ pkgs, gotgPkgs, ... }:
{
  emulator = gotgPkgs.sfa-recomp;
  bin = "sfa";
  nativePort = true;
  configurable = false;
  isolate = true;
  padEmulator = null;
  saveStates = null;
  legacyPaths = [ ];

  # A disc on the command line skips the start screen, and with it the only
  # GitHub update check; the variable is upstream's switch for that check.
  env.SFA_NO_UPDATE_CHECK = "1";

  args = [
    "{fullscreen}"
    "{state}/assets/disc.iso"
  ];

  path = [ pkgs.dolphin-emu ];

  preLaunch = ''
    state="$(cd "''${state:?}" && pwd)"
    target="$(realpath "$target")"
    assets="$state/assets"
    disc="$assets/disc.iso"
    mkdir -p "$state/user" "$assets"
    # `gotg uninstall` removes a tree carrying the marker; saves never take it.
    touch "$assets/.gotg-derived"

    # An ISO or GCM has the GameCube magic at 0x1C; anything else is converted.
    if [ "$(od -An -tx1 -j28 -N4 "$target" | tr -d ' \n')" = c2339f3d ]; then
      rm -f "''${disc:?}.stamp"
      ln -sfn "$target" "$disc"
    else
      want="$(stat -c '%s %Y' "$target")"
      if [ ! -f "$disc" ] || [ -L "$disc" ] || [ "$(cat "$disc.stamp" 2>/dev/null)" != "$want" ]; then
        echo "first run: converting $target to ISO for sfa-recomp (about 1.3 GB, only this once)" >&2
        rm -rf "''${disc:?}" "''${disc:?}.stamp" "''${disc:?}.part" "''${assets:?}/tool"
        # -u: its scratch user folder, which would otherwise land in XDG_DATA_HOME.
        if ! dolphin-tool convert -u "$assets/tool" -f iso -i "$target" -o "$disc.part"; then
          rm -rf "''${disc:?}.part" "''${assets:?}/tool"
          echo "could not convert $target for sfa-recomp" >&2
          exit 1
        fi
        rm -rf "''${assets:?}/tool"
        mv "$disc.part" "$disc"
        echo "$want" >"$disc.stamp"
      fi
    fi
    id="$(head -c 6 "$disc")"
    if [ "$id" != GF7E01 ]; then
      [ -L "$disc" ] || rm -f "''${disc:?}" "''${disc:?}.stamp"
      echo "sfa-recomp plays only the USA disc (GF7E01), not $id" >&2
      exit 1
    fi

    # Belt and braces with SFA_NO_UPDATE_CHECK, for a start screen the player
    # opens; the rest of launcher.cfg is the player's.
    cfg="$state/user/launcher.cfg"
    if [ -f "$cfg" ]; then
      sed -i '/^check_updates=/d' "$cfg"
    fi
    echo check_updates=0 >>"$cfg"

    # Everything it writes is relative to user/ in the working directory.
    cd "$state"
  '';

  # The card is GCI files. user/netplay is a copy of an online host's card.
  saves = [ "user/GF7E01/card_a/**" ];
  saveSettings = [
    "user/launcher.cfg"
    "user/story_pilot.cfg"
    "user/mods.cfg"
    "user/online.cfg"
  ];
}
