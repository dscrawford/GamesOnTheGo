# Mario Kart 64 on SpaghettiKart, Harbour Masters' native port, four pads plug
# and play. The archive is made by Torch before the first launch, since the
# port's own extractor waits on two popups no pad can answer.
#
# The matching half is src/client/data/overrides.json marking the entry
# `unzip`: Torch reads a bare .z64.
{
  pkgs,
  gotgPkgs,
  lib,
  helpers,
  ...
}:
let
  port = gotgPkgs.spaghettikart;
  torch = gotgPkgs.spaghettikart-torch;
  share = "${port}/share/spaghettikart";
  # The name SpaghettiKart's config.yml gives the US cartridge's archive.
  archive = "mk64.o2r";
in
{
  emulator = port;
  bin = "Spaghettify";
  nativePort = true;
  controlDefaults = true;
  # As PaperBoat: SDL2's gamecontrollerdb knows no Deck clone.
  padIdentity = "xbox360";
  configurable = false;
  isolate = true;
  args = [ ];
  path = [ pkgs.jq ];
  # Both handlers, as harkinianPort: the same zip arrives as either.
  recipes =
    let
      unpacked = [
        helpers.steps.unzip
        helpers.steps.placeTree
      ];
    in
    {
      single_file = unpacked;
      no_intro_set = unpacked;
    };

  preLaunch = ''
    export SHIP_HOME="''${state:?}/kart"
    mkdir -p "$SHIP_HOME"
    # It also scans its working directory for a .z64 when the archive is missing.
    cd "$SHIP_HOME"

    # No lus-cvars.cmake: libultraship's unprefixed Compat.h names.
    ${helpers.lusSettings {
      file = ''"$SHIP_HOME/spaghettify.cfg.json"'';
      unsaid = {
        gControlNav = 1;
        gSdlWindowedFullscreen = 1;
        gMatchRefreshRate = 1;
        gMSAAValue = 4;
      };
      pads.ports = 4;
    }}

    # An archive from another port version is re-made rather than trusted.
    kart_stamp="$SHIP_HOME/.gotg-archive-version"
    if [ "$(cat "$kart_stamp" 2>/dev/null)" != "${lib.getVersion port}" ]; then
      rm -f "$SHIP_HOME/${archive}"
    fi

    if [ ! -e "$SHIP_HOME/${archive}" ]; then
      echo "first run: extracting game assets from $target -- once" >&2
      kart_work="''${state:?}/.extract"
      rm -rf "$kart_work"
      mkdir -p "$kart_work"
      # Without mods.toml inside, the port asks whether to load the archive at all.
      # Torch exits 0 on a ROM it has no config for, having written nothing.
      (cd "$kart_work" && ${torch}/bin/torch o2r -s "${share}" -d "$kart_work" \
        -a "${share}/meta/mods.toml" "$target" >"$kart_work/torch.log" 2>&1) &&
        [ -s "$kart_work/${archive}" ] || {
        tail -20 "$kart_work/torch.log" >&2
        echo "could not extract SpaghettiKart's assets from $target" >&2
        exit 1
      }
      mv -f "$kart_work/${archive}" "$SHIP_HOME/${archive}"
      printf '%s' "${lib.getVersion port}" >"$kart_stamp"
      rm -rf "$kart_work"
    fi
  '';

  # The archive is remade from the ROM anywhere, so it does not travel.
  saves = [
    "kart/default.sav"
    "kart/controllerPak_header.sav"
    "kart/controllerPak_file_*.sav"
    "kart/spaghettify.cfg.json"
  ];
  saveExcludes = [
    "kart/*.o2r"
    "kart/logs/**"
    "kart/mods/**"
    "kart/imgui.ini"
  ];
}
