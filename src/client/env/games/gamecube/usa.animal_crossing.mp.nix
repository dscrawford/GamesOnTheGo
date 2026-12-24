# Animal Crossing online -- `gotg play usa.animal_crossing mp`: ACGC-PC-Multiplayer
# under Wine, hosting on UDP 7777. Its saves are its own, never Nookery's GCI.
{
  pkgs,
  gotgPkgs,
  ...
}:
let
  # Every PE in the release is x86-64; wineWow is uncached and buys nothing.
  wine = pkgs.wine64Packages.stagingFull;
  # gotg-acgc-mp <dir> [args]: run from <dir>, with a Wine prefix of its own so
  # split-screen copies in separate sandboxes never share a wineserver.
  run = pkgs.writeShellApplication {
    name = "gotg-acgc-mp";
    runtimeInputs = [ wine ];
    text = ''
      dir="''${1:?player directory required}"
      shift
      export WINEPREFIX="$dir/prefix"
      # No Mono or Gecko dialogs: one nobody can see from Steam looks like a hang.
      export WINEDLLOVERRIDES="mscoree,mshtml="
      export WINEDEBUG="''${WINEDEBUG:--all}"
      if [ ! -d "$WINEPREFIX/drive_c" ]; then
        echo "first run: preparing the Wine prefix in $WINEPREFIX" >&2
        wineboot --init >/dev/null 2>&1 || true
      fi
      cd "$dir"
      exec wine ${gotgPkgs.acgc-mp}/share/acgc-mp/AnimalCrossing.exe "$@"
    '';
  };
in
{
  emulator = run;
  bin = "gotg-acgc-mp";
  nativePort = true;
  configurable = false;
  isolate = true;
  args = [
    "{state}/acgc-mp"
    "--host"
  ];

  path = [ pkgs.dolphin-emu ];

  preLaunch = ''
    # The port reads ISO, not the RVZ gotg keeps: converted once, shared by every player.
    gotg_disc="$state/acgc-mp-rom"
    if [ ! -f "$gotg_disc/animal_crossing.iso" ]; then
      echo "first run: converting the disc to ISO for the multiplayer port (about 1.4GB, once)" >&2
      mkdir -p "$gotg_disc"
      dolphin-tool convert -u "$state/.dolphin-tool" -i "$target" \
        -o "$gotg_disc/animal_crossing.iso.part" -f iso
      mv "$gotg_disc/animal_crossing.iso.part" "$gotg_disc/animal_crossing.iso"
    fi

    # gotg_acmp_home <dir> <fullscreen 0|1|2>: a player's working directory, which
    # is where the port looks for rom/, shaders/, save/ and settings.ini.
    gotg_acmp_home() {
      mkdir -p "$1/save"
      ln -sfn "$gotg_disc" "$1/rom"
      # Its shaders are read from the working directory too, not beside the exe.
      ln -sfn ${gotgPkgs.acgc-mp}/share/acgc-mp/shaders "$1/shaders"
      if [ -f "$1/settings.ini" ]; then
        sed -i "s/^fullscreen *=.*/fullscreen = $2/" "$1/settings.ini"
      else
        printf '[Graphics]\nfullscreen = %s\n' "$2" >"$1/settings.ini"
      fi
    }
    gotg_acmp_home "$state/acgc-mp" "$([ -n "''${gotg_fullscreen:-}" ] && echo 2 || echo 0)"
  '';

  saves = [ "acgc-mp/save/**" ];
  saveSettings = [ "acgc-mp/settings.ini" ];
  saveExcludes = [
    "acgc-mp/rom/**"
    "acgc-mp/prefix/**"
  ];
}
