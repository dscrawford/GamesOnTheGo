# Mario Kart: Double Dash!! on MKDD-NX, the static recompilation (OpenGL 4.5,
# SDL2 pads), not Dolphin. It reads the RVZ itself and takes only GM4E01.
{ pkgs, gotgPkgs, ... }:
let
  port = gotgPkgs.mkdd-nx;
in
{
  emulator = port;
  bin = "mkdd-nx";
  nativePort = true;
  configurable = false;
  isolate = true;
  padEmulator = null;
  saveStates = null;
  legacyPaths = [ ];

  args = [ "{target}" ];

  preLaunch = ''
    # The game keeps config/, save/, logs/ and mods/ beside $APPIMAGE and
    # chdirs there; "Restart now" (LAN play) execs $APPIMAGE again.
    user="''${state:?}/user"
    assets="$state/assets"
    mkdir -p "$user/config" "$assets/mods"
    ln -sfn ${port}/bin/mkdd-nx "$user/MKDD-NX.AppImage"
    export APPIMAGE="$user/MKDD-NX.AppImage"
    # mods/ gets the trick tracks and coin layouts the game writes out of
    # itself and the disc: `gotg uninstall` removes a tree carrying the
    # marker, and saves never take it.
    touch "$assets/.gotg-derived"
    if [ ! -L "$user/mods" ]; then
      [ ! -d "$user/mods" ] || cp -a "$user/mods/." "$assets/mods/"
      rm -rf "''${user:?}/mods"
      ln -s ../assets/mods "$user/mods"
    fi

    # The game rewrites the whole file (keys, window, audio); only these two are ours.
    # auto_update is inert on Linux (no updater there) but stays off.
    ini="$user/config/windows.ini"
    touch "$ini"
    ${pkgs.gnused}/bin/sed -i -e '/^fullscreen=/d' -e '/^auto_update=/d' "$ini"
    printf 'fullscreen=%d\nauto_update=0\n' "$([ -n "''${gotg_fullscreen:-}" ] && echo 1 || echo 0)" >>"$ini"
  '';

  # save/card_a holds the .gci, save/backup the previous copy of each.
  saves = [ "user/save/**" ];
  saveSettings = [
    "user/config/settings.ini"
    "user/config/color.ini"
    "user/config/windows.ini"
  ];
}
