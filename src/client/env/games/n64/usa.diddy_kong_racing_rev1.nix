# Diddy Kong Racing on DKR-R, ThatGuyMcd's N64Recomp/RT64 port, offline, in
# place of RetroArch. `--rom` starts the game straight away, past the port's
# launcher; settings and saves go to {state}/dkr-r through `--config`.
#
# DKR-R reaches out by itself at every start, launcher or not: its Mod Store
# fetches the mod catalogue and friend presence opens a PeerJS WebSocket, and
# no setting turns either off. So this launch runs it in a network namespace
# with only loopback (pkgs/dkr-r/offline.sh). The `online` variant is the one
# with network, for lobbies. The update check (launcher only) and crash
# reports stay off in both.
{
  pkgs,
  helpers,
  gotgPkgs,
  ...
}:
let
  unpacked = [
    helpers.steps.unzip
    helpers.steps.placeTree
  ];
in
{
  emulator = gotgPkgs.dkr-r;
  bin = "dkr-r-offline";
  nativePort = true;
  configurable = false;
  isolate = true;
  # Its own controller database: a clone of an unknown pad maps to nothing.
  padIdentity = "xbox360";
  padEmulator = null;
  controlDefaults = true;
  saveStates = null;
  legacyPaths = [ ];

  args = [
    "--config"
    "{state}/dkr-r"
    "--rom"
    "{target}"
  ];
  recipes = {
    single_file = unpacked;
    no_intro_set = unpacked;
  };
  env = {
    HOME = "{state}";
    # Answers the port's crash-report question with "no", as its button does.
    DKR_CRASH_REPORTS = "decline";
  };
  path = [ pkgs.jq ];

  preLaunch = ''
    # The online variant plays this one's saves (savesOf).
    data="''${saves_state:-$state}/dkr-r"
    mkdir -p "$data/updates"
    # Where the port stores its own copy; the launcher (online) picks it up.
    [ -f "$data/dkr.us.v77.z64" ] || cp -f "$target" "$data/dkr.us.v77.z64"
    chmod 700 "$data/updates"
    # The launcher's update check at start (updates/update_service.cpp reads
    # "automatic"); a check the player asks for from the launcher still works.
    prefs="$data/updates/preferences.json"
    [ -f "$prefs" ] && jq -e 'type == "object"' "$prefs" >/dev/null 2>&1 || echo '{}' >"$prefs"
    jq '.automatic = false' "$prefs" >"$prefs.gotg" && mv "$prefs.gotg" "$prefs"

    # window_mode: 0 windowed, 1 full screen (runtime_ui.cpp); the rest is the player's.
    ini="$data/dkr-port-settings.ini"
    mode="$([ -n "''${gotg_fullscreen:-}" ] && echo 1 || echo 0)"
    touch "$ini"
    if grep -q '^window_mode=' "$ini"; then
      sed -i "s/^window_mode=.*/window_mode=$mode/" "$ini"
    else
      echo "window_mode=$mode" >>"$ini"
    fi
    ${import ../../emulators/dkr-r-controls.nix { inherit pkgs; }}/bin/gotg-dkr-r-controls "$ini"
  '';

  # Vanilla and modded EEPROMs, Controller Paks (ghosts) and the settings.
  saves = [
    "dkr-r/saves/**"
    "dkr-r/controller-pak-*.mpk"
    "dkr-r/achievements/**"
  ];
  # Not online-profile/: it holds the player's private friend key.
  saveSettings = [
    "dkr-r/dkr-port-settings.ini"
    # Without it, another machine would seed the player's ini again.
    "dkr-r/.gotg-controls"
  ];
  saveExcludes = [
    "dkr-r/**/*.lock"
    "dkr-r/*.z64"
  ];
}
