# Nintendo 64 on ares, the emulator it ran on before RetroArch:
# `gotg play <id> ares`, or GOTG_EMULATOR=ares for every game on a machine.
# A game that prefers it (the 3-game Mario Party 3 combo, too big for
# mupen64plus) runs here by default.
#
# No `system` yet: ares files saves under a directory named for the console, and
# nobody has read this one's name off "{state}/saves/" after a launch. Until
# then this platform adopts nothing -- a guess would copy old saves somewhere
# ares never reads, which looks exactly like losing them.
{ pkgs, helpers, ... }:
let
  # A twin plays env-n64's save set, kept in ares' own files. They are copied
  # into this environment before ares starts and back after it exits, so its
  # save states (beside them, which ares cannot put elsewhere) stay its own.
  # Whatever a copy would replace is kept in ares/kept first.
  wrapper = pkgs.writeShellScriptBin "ares" ''
    state="$GOTG_ARES_STATE" saves="''${GOTG_ARES_SAVES:-$GOTG_ARES_STATE}"
    copy() {
      for f in "$1/saves/Nintendo 64"/*.eeprom "$1/saves/Nintendo 64"/*.ram \
        "$1/saves/Nintendo 64"/*.flash "$1/saves/Nintendo 64"/*.rtc "$1/saves/Nintendo 64"/*.pak; do
        [ -f "$f" ] || continue
        to="$2/saves/Nintendo 64/''${f##*/}"
        ! cmp -s "$f" "$to" || continue
        if [ -f "$to" ]; then
          mkdir -p "$state/ares/kept"
          cp -p "$to" "$state/ares/kept/''${f##*/}.$(date -u +%Y%m%dT%H%M%SZ)"
        fi
        mkdir -p "$2/saves/Nintendo 64"
        cp -p "$f" "$to"
      done
    }
    if [ "$saves" != "$state" ]; then
      copy "$saves" "$state"
      # Save states made when env-n64 itself ran ares are this twin's now;
      # one already here is never replaced.
      for f in "$saves/saves/Nintendo 64"/*.bs[0-9]; do
        [ -f "$f" ] && [ ! -e "$state/saves/Nintendo 64/''${f##*/}" ] || continue
        mkdir -p "$state/saves/Nintendo 64"
        cp -p "$f" "$state/saves/Nintendo 64/"
      done
    fi
    "''${GOTG_ARES_BIN:-${pkgs.ares}/bin/ares}" "$@" &
    child=$!
    trap 'kill -TERM "$child" 2>/dev/null' TERM INT HUP
    status=0
    wait "$child" || status=$?
    while kill -0 "$child" 2>/dev/null; do wait "$child" || status=$?; done
    [ "$saves" = "$state" ] || copy "$state" "$saves"
    exit "$status"
  '';
in
helpers.aresPlatform {
  platform = "n64";
  console = "Nintendo64";
  # PaperBoat's HD pack is the first mod to travel as an extra: a .o2r beside
  # the ROM, which the game's launcher links in (gotg_extra).
  recipe = helpers.bundleRecipe [ "*.o2r" ];
  # The Deck's profile (panel and television), inherited by every ares N64
  # variant (the Mario Party combos, Smash Remix) along with the args.
  # paraLLEl-RDP at 2x ("HD"): full speed and even pacing come before
  # sharpness. The VI filter (anti-aliasing, divot, dither) is off: it blurs
  # the upscaled picture back down. A desktop keeps ares' defaults.
  # scripts/deck-n64-bench.sh measures the Deck's choice;
  # docs/research/n64-on-deck.md has the numbers.
  machineSettings.deck = {
    "Video/Quality" = "HD";
    "Video/DisableVideoInterfaceProcessing" = "true";
  };
}
// {
  emulator = wrapper;
  setup = ''
    export GOTG_ARES_STATE="$state" GOTG_ARES_SAVES="''${saves_state:-$state}"
  '';
  # ares' Expansion Pak is a setting a person's settings.bml can turn off.
  expansionPakArgs = [
    "--setting"
    "Nintendo64/ExpansionPak=true"
  ];
}
