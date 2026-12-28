# Fire Emblem: Path of Radiance on fepor-recomp, a static recompilation of the
# disc's code (Cranelift, wgpu, SDL3 pads), not Dolphin. It reads the RVZ
# directly. Saves are its own: a raw card, where Dolphin here writes GCI folders.
{ pkgs, gotgPkgs, ... }:
{
  emulator = gotgPkgs.fepor-recomp;
  bin = "fepor-game";
  nativePort = true;
  configurable = false;
  isolate = true;
  padIdentity = "xbox360";
  padEmulator = null;
  saveStates = null;
  legacyPaths = [ ];

  # fepor-game takes these two and nothing else; without --game it wants the
  # copy `fepor-recomp prepare` extracts, which this does not make.
  args = [
    "--data"
    "{state}/data"
    "--game"
    "{target}"
  ];

  path = [ pkgs.yq-go ];

  preLaunch = ''
    data="''${state:?}/data"
    assets="$state/assets"
    mkdir -p "$data" "$assets"
    # `gotg uninstall` removes a tree carrying the marker; saves never take it.
    touch "$assets/.gotg-derived"
    # Logs and bug-report bundles are per machine: kept out of the save tree.
    for d in logs bug-reports; do
      mkdir -p "$assets/$d"
      [ -e "$data/$d" ] || ln -s "$assets/$d" "$data/$d"
    done

    # A missing card would be made unformatted: the game calls it corrupted,
    # asks to format with No selected, then offers only "Start without saving".
    # A first launch gets an empty formatted one; an existing card is never touched.
    card="$data/memcards/MemoryCardA.USA.raw"
    if [ ! -e "$card" ]; then
      mkdir -p "''${card%/*}"
      cp ${gotgPkgs.fepor-recomp.blankCard} "$card.new"
      chmod u+w "$card.new"
      mv "$card.new" "$card"
    fi

    # Full screen as launched; Discord presence off; pads heard without focus,
    # which a game started from Game Mode may never get. The rest is the player's.
    settings="$data/settings.toml"
    [ -f "$settings" ] && yq -p toml -o toml . "$settings" >/dev/null 2>&1 || : >"$settings"
    yq -p toml -o toml -i "
      .video.fullscreen = $([ -n "''${gotg_fullscreen:-}" ] && echo true || echo false) |
      .presence.enabled = false |
      .input.ignore_when_unfocused = false" "$settings"
  '';

  # The card (MemoryCardA.USA.raw), the backups it keeps of it, save states
  # (F5-F8), play time and the player's own cheats and mods.
  saves = [
    "data/memcards/**"
    "data/states/**"
    "data/playtime.toml"
    "data/cheats/**"
    "data/cheats.toml"
    "data/mods/**"
  ];
  saveSettings = [
    "data/settings.toml"
    "data/input.toml"
  ];
  saveExcludes = [ "data/screenshots/**" "data/videos/**" ];
}
