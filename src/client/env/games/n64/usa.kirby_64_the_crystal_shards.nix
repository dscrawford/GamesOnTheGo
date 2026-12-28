# Kirby 64: The Crystal Shards on HALBERD, an N64Recomp/RT64 recompilation with up to 4-player co-op, in place of ares.
#
# HALBERD accepts the USA ROM alone (SHA-1 6cea2d46b929a3bb347b060a77fccc83526fb855),
# which is this catalog entry; it travels zipped, so data/overrides.json marks
# it unzip. Unlike the RecompFrontend ports it has no launcher screen: the ROM,
# the data folder and the window mode are command-line options (`--help`), and
# it boots straight into the game, recompiling the game code from the ROM at
# start. Its network code (co-op over the internet, UPnP, STUN) runs only when
# the player hosts or joins a room in its Online menu, so it runs plainly.
{ helpers, gotgPkgs, ... }:
let
  # Its data folder, put where recomp-quit.sh watches for saves settling.
  dir = "halberd-recomp";
in
helpers.recompPort {
  emulator = gotgPkgs.halberd;
  bin = "halberd-recomp";
  inherit dir;
}
// {
  # Its controls live in settings.toml, not RecompFrontend's controls.json,
  # with a pad and keyboard per player; its own mapping stands.
  controlDefaults = false;
  args = [
    "--data-dir"
    "{state}/.config/${dir}"
    "--rom"
    "{target}"
    "{fullscreen}"
  ];
  env = {
    HOME = "{state}";
    # Never a GTK window asking for the ROM or showing an error.
    HALBERD_NO_DIALOGS = "1";
  };
  # The menu saves [window] fullscreen to settings.toml, and with no flag that
  # decides; --windowed makes the launch decide either way.
  #
  # Its defaults put player 1 on the keyboard alone, so a lone pad lands on
  # port 2 and the title screen and menus, which read player 1, ignore it.
  # The first launch seeds "both"; HALBERD fills in the rest, and after
  # that the file is the player's.
  preLaunch = ''
    settings="$state/.config/${dir}/settings.toml"
    if [ ! -e "$settings" ]; then
      mkdir -p "$state/.config/${dir}"
      printf '[input]\nplayer_1 = "both"\n' >"$settings"
    fi
    [ -n "$gotg_fullscreen" ] || gotg_fullscreen=--windowed
  '';
  # Which mods are on (mods.json) and their options are choices, so they
  # travel; the mods themselves, cache/ (the recompiled code) and filters/ are
  # copied or derived again at launch.
  saves = [
    ".config/${dir}/saves/**"
    ".config/${dir}/mod_config/**"
  ];
  saveSettings = [
    ".config/${dir}/settings.toml"
    ".config/${dir}/mods.json"
  ];
}
