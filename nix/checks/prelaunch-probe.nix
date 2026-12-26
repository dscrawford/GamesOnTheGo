# The settings a launch writes before the game starts, run rather than read.
#
# A preLaunch is shell text that edits an emulator's config for the machine it
# finds itself on, and every part of it that does anything runs only
# on a real machine. The Deck profiles, the helpers that turn on `GOTG_MACHINE`,
# the idempotent cheat merge: each can be wrong in a way that builds, passes
# shellcheck and does nothing until somebody launches a game on that hardware
# and sees the frame rate, the memory or the dock mode be wrong. A helper that
# replaces several hand-written scripts must leave the same file, and
# byte-identical text is not the test.
#
# Each probe takes the preLaunch text a helper produces, runs it under bash
# with the options the launcher uses (errexit, nounset, pipefail) in a scratch
# state directory, with GOTG_MACHINE and GOTG_EXTERNAL_DISPLAY set the way the
# probe wants them, and asserts on the files it wrote. Nothing here builds an
# emulator: the text is taken from the helper directly (the environments'
# `preLaunch` attribute is the same string the launcher embeds), and only the
# store paths the snippet really runs are kept in its context. That is jq,
# the ini files, the two small exefs files and the probe's own fixtures; the
# emulator, its Python and the rest are dropped, and the branches that would
# run them are not entered.
#
# `LD_PRELOAD` is not set in the sandbox, so the gotcha that `cheatsOn` and the
# UltraCam copy loop guard against (sdl2-compat aborting a preloaded `cmp` or
# `grep`) is not reproduced; what it protects is that the loops still decide
# right, which is asserted. That the `LD_PRELOAD=''` prefix is there is the
# launcher greps' job.
{ pkgs }:
let
  inherit (pkgs) lib;
  helpers = import ../../src/client/env/machinery/helpers.nix { inherit pkgs lib; };

  # The platform's own preLaunch, with the emulator named by a string: it is
  # only ever interpolated into a command that the probe does not reach (the
  # first-run config generation, which needs the config to be absent).
  switchEnv = import ../../src/client/env/switch.nix {
    inherit pkgs helpers;
    gotgPkgs.ryubing = "/nonexistent/ryubing";
  };

  # The few store paths a snippet runs. Anything else in a preLaunch's context
  # is an emulator or a tool for a branch the probes do not enter, and keeping
  # it would build it.
  keptName = "(jq-[0-9.]+|gawk-[0-9.]+|Main\\.ini|maxlastbreath\\.ini|main\\.npdm|subsdk3|probe-.*)";
  keep =
    text:
    let
      context = builtins.getContext text;
      nameOf = path: lib.removeSuffix ".drv" (builtins.substring 33 (-1) (builtins.baseNameOf path));
      wanted = lib.filterAttrs (path: _: builtins.match keptName (nameOf path) != null) context;
    in
    builtins.appendContext (builtins.unsafeDiscardStringContext text) wanted;
  script = name: text: pkgs.writeText "probe-${name}.sh" (keep text);

  # PaperBoat's preLaunch, with the port and its extractor as bare names (the
  # archive and its stamp exist in the probe, so neither is run). gotg_extra
  # is the launcher's (machinery/lib.nix); the probe carries a copy of its
  # contract -- the first regular file matching a glob directly under
  # $install/extras, nothing and status 0 when there is none.
  gotgExtra = ''
    gotg_extra() {
      local f
      for f in "$install"/extras/$1; do
        if [ -f "$f" ]; then printf '%s\n' "$f"; return 0; fi
      done
      return 0
    }
  '';
  paperboatEnv = import ../../src/client/env/games/n64/usa.paper_mario.paperboat.nix {
    inherit pkgs lib helpers;
    gotgPkgs = {
      paperboat = {
        name = "paperboat-1.0";
        version = "1.0";
        outPath = "/nonexistent/paperboat";
      };
      paperboat-torch = "/nonexistent/torch";
    };
  };

  threedsEnv = import ../../src/client/env/3ds.nix { inherit pkgs helpers; };

  ps2Env = import ../../src/client/env/ps2.nix { inherit pkgs lib helpers; };

  animalCrossingEnv = import ../../src/client/env/games/gamecube/usa.animal_crossing.nix {
    inherit pkgs helpers;
    gotgPkgs.nookery = "/nonexistent/nookery";
  };

  # Fixtures the Ryujinx mod helpers copy from.
  modDir = pkgs.runCommand "probe-mod" { } ''
    mkdir -p $out/exefs
    echo patch >$out/exefs/1.0.0.pchtxt
  '';
  cheats = pkgs.writeText "probe-enabled-cheats" ''
    AAAA-<one Cheat>
    BBBB-<two Cheat>
  '';

  scripts = {
    totk =
      script "totk"
        (helpers.totkUltraCam {
          fps = 120;
          width = 2560;
          height = 1440;
          shadows = 2048;
        }).preLaunch;
    botw = script "botw" (helpers.botwUltraCam { fps = 120; }).preLaunch;
    dram = script "dram" (helpers.ryujinxDram 2).preLaunch;
    heavy =
      script "heavy"
        (helpers.ryujinxModOnly {
          titleId = "0100000000000001";
          name = "heavy";
          dir = modDir;
          onDeck = false;
        }).preLaunch;
    light =
      script "light"
        (helpers.ryujinxModOnly {
          titleId = "0100000000000002";
          name = "light";
          dir = modDir;
          enabledCheats = cheats;
        }).preLaunch;
    lus = script "lus" (
      helpers.lusSettings {
        file = ''"$cfg"'';
        unsaid = {
          "gOne.Two" = 1;
          "gFlag" = true;
          "gBar" = 3;
        };
      }
    );
    switch = script "switch" switchEnv.preLaunch;
    paperboat = script "paperboat" (gotgExtra + paperboatEnv.preLaunch);
    threeds = script "3ds" threedsEnv.preLaunch;
    animalCrossing = script "animal-crossing" animalCrossingEnv.preLaunch;
    ps2 = script "ps2" ps2Env.preLaunch;
  };
in
pkgs.runCommand "check-prelaunch-probe"
  {
    nativeBuildInputs = [
      pkgs.jq
      pkgs.unzip
      pkgs.zip
    ];
  }
  ''
    failed=
    fail() { echo "FAIL: $*" >&2; failed=1; }

    # A scratch state directory with a Ryujinx config in it (unless SEED is
    # empty), printed so the caller keeps it.
    fresh() {
      d="$TMPDIR/$1"
      rm -rf "$d"
      mkdir -p "$d/config/Ryujinx"
      [ -z "''${SEED:-}" ] || printf '%s\n' "$SEED" >"$d/config/Ryujinx/Config.json"
      echo "$d"
    }

    # launch <dir> <script> [VAR=value ...]: the snippet, run as the launcher
    # runs it, with only what the launcher sets and what the probe adds.
    launch() {
      d="$1"; s="$2"; shift 2
      env -i PATH="$PATH" XDG_CONFIG_HOME="$d/config" state="$d/state" \
        gotg_fullscreen= install= "$@" \
        bash -euo pipefail "$s" 2>"$d/stderr" ||
        { fail "$s exited nonzero"; cat "$d/stderr" >&2; }
    }

    # config <dir> <jq filter>: the Ryujinx config satisfies the filter.
    config() {
      jq -e "$2" "$1/config/Ryujinx/Config.json" >/dev/null ||
        { fail "$1: Config.json is not $2"; jq -c . "$1/config/Ryujinx/Config.json" >&2; }
    }

    # has <file> <text>: the file contains the text.
    has() { grep -qF -- "$2" "$1" || { fail "$1 lacks: $2"; cat "$1" >&2; }; }

    SEED='{"dram_size":7,"vsync_mode":1,"enable_custom_vsync_interval":false,"custom_vsync_interval":0,"docked_mode":true,"update_checker_type":"On","show_confirm_exit":true,"start_fullscreen":false,"ignore_missing_services":false}'

    echo "== UltraCam, Tears of the Kingdom"
    d=$(fresh totk-desktop)
    launch "$d" ${scripts.totk}
    config "$d" '.dram_size == 2 and .vsync_mode == 2 and .enable_custom_vsync_interval == true and .custom_vsync_interval == 120'
    ini="$d/config/Ryujinx/sdcard/UltraCam/TOTK/Config"
    has "$ini" 'MaxFPS = 120.0'
    has "$ini" 'DynamicFPS = True'
    has "$ini" 'Docked = {2560.00, 1440.00}'
    has "$ini" 'Shadows = 2048'
    for f in main.npdm subsdk3; do
      [ -s "$d/config/Ryujinx/mods/contents/0100f2c0115b6000/UltraCam/exefs/$f" ] || fail "totk: $f not installed"
    done
    # Run again: nothing to install, and the settings are the same.
    launch "$d" ${scripts.totk}
    grep -q 'installed UltraCam' "$d/stderr" && fail "totk: reinstalled the exefs files on the second launch"
    config "$d" '.dram_size == 2 and .custom_vsync_interval == 120'

    d=$(fresh totk-deck)
    launch "$d" ${scripts.totk} GOTG_MACHINE=deck
    # The Deck profile: no cap above 60, the dock's render no larger than
    # 1080p, shadows at 512, the console's own 4 GiB.
    config "$d" '.dram_size == 0 and .vsync_mode == 0 and .enable_custom_vsync_interval == false'
    ini="$d/config/Ryujinx/sdcard/UltraCam/TOTK/Config"
    has "$ini" 'MaxFPS = 60.0'
    has "$ini" 'Docked = {1920.00, 1080.00}'
    has "$ini" 'Handheld = {1280.00, 720.00}'
    has "$ini" 'Shadows = 512'

    echo "== UltraCam, Breath of the Wild"
    mod="config/Ryujinx/mods/contents/01007ef00011e000/!!!BOTW Optimizer"
    d=$(fresh botw-desktop)
    launch "$d" ${scripts.botw}
    config "$d" '.dram_size == 7 and .vsync_mode == 2 and .custom_vsync_interval == 120'
    has "$d/$mod/romfs/UltraCam/maxlastbreath.ini" 'MaxFramerate = 120'
    has "$d/$mod/romfs/UltraCam/maxlastbreath.ini" 'Width = 1920'
    [ -s "$d/$mod/exefs/subsdk3" ] || fail "botw: subsdk3 not installed"

    d=$(fresh botw-deck-panel)
    launch "$d" ${scripts.botw} GOTG_MACHINE=deck
    config "$d" '.vsync_mode == 0 and .enable_custom_vsync_interval == false'
    has "$d/$mod/romfs/UltraCam/maxlastbreath.ini" 'MaxFramerate = 60'
    has "$d/$mod/romfs/UltraCam/maxlastbreath.ini" 'Width = 1280'
    has "$d/$mod/romfs/UltraCam/maxlastbreath.ini" 'Height = 720'

    d=$(fresh botw-deck-dock)
    launch "$d" ${scripts.botw} GOTG_MACHINE=deck GOTG_EXTERNAL_DISPLAY=1
    has "$d/$mod/romfs/UltraCam/maxlastbreath.ini" 'MaxFramerate = 60'
    has "$d/$mod/romfs/UltraCam/maxlastbreath.ini" 'Width = 1920'
    has "$d/$mod/romfs/UltraCam/maxlastbreath.ini" 'Height = 1080'

    echo "== Ryujinx helpers"
    d=$(fresh dram-desktop)
    launch "$d" ${scripts.dram}
    config "$d" '.dram_size == 2'
    d=$(fresh dram-deck)
    launch "$d" ${scripts.dram} GOTG_MACHINE=deck
    config "$d" '.dram_size == 7'
    # No config yet is a message, not a failure: the platform generates it.
    d=$(SEED= fresh dram-noconfig)
    launch "$d" ${scripts.dram}
    has "$d/stderr" 'no Ryujinx config yet'

    # A mod a Deck cannot afford: installed elsewhere, removed there if an
    # earlier launch left it, and never installed there to begin with.
    d=$(fresh heavy-desktop)
    contents="$d/config/Ryujinx/mods/contents/0100000000000001"
    launch "$d" ${scripts.heavy}
    [ -f "$contents/heavy/exefs/1.0.0.pchtxt" ] || fail "heavy: not installed off a Deck"
    launch "$d" ${scripts.heavy} GOTG_MACHINE=deck
    [ ! -e "$contents/heavy" ] || fail "heavy: still installed after a Deck launch"
    has "$d/stderr" 'removed the heavy mod'
    d=$(fresh heavy-deck)
    launch "$d" ${scripts.heavy} GOTG_MACHINE=deck
    [ ! -e "$d/config/Ryujinx/mods/contents/0100000000000001/heavy" ] || fail "heavy: installed on a Deck"
    # A mod without onDeck = false is installed on a Deck.
    d=$(fresh light-deck)
    launch "$d" ${scripts.light} GOTG_MACHINE=deck
    [ -f "$d/config/Ryujinx/mods/contents/0100000000000002/light/exefs/1.0.0.pchtxt" ] || fail "light: not installed on a Deck"

    # Cheats merge into the game's list: ours added, theirs and a line we
    # already have left as they were, and a second launch changes nothing.
    d=$(fresh cheats)
    enabled="$d/config/Ryujinx/mods/contents/0100000000000002/cheats/enabled.txt"
    mkdir -p "$(dirname "$enabled")"
    printf 'ZZZZ-<theirs Cheat>\nAAAA-<one Cheat>\n' >"$enabled"
    launch "$d" ${scripts.light}
    [ "$(wc -l <"$enabled")" = 3 ] || { fail "cheats: expected 3 lines"; cat "$enabled" >&2; }
    has "$enabled" 'ZZZZ-<theirs Cheat>'
    has "$enabled" 'AAAA-<one Cheat>'
    has "$enabled" 'BBBB-<two Cheat>'
    [ "$(grep -c 'switched a light cheat on' "$d/stderr")" = 1 ] || fail "cheats: should have switched exactly one on"
    launch "$d" ${scripts.light}
    [ "$(wc -l <"$enabled")" = 3 ] || { fail "cheats: second launch changed the list"; cat "$enabled" >&2; }
    grep -q 'switched a' "$d/stderr" && fail "cheats: second launch switched something on again"

    echo "== lusSettings"
    d=$(fresh lus-new)
    cfg="$d/lus.json"
    launch "$d" ${scripts.lus} cfg="$cfg"
    jq -e '.CVars.gOne.Two == 1 and .CVars.gFlag == 1 and .CVars.gBar == 3 and .Window.Fullscreen.Enabled == false' "$cfg" >/dev/null ||
      { fail "lus: new file"; cat "$cfg" >&2; }
    d=$(fresh lus-new-fullscreen)
    cfg="$d/lus.json"
    launch "$d" ${scripts.lus} cfg="$cfg" gotg_fullscreen=1
    jq -e '.Window.Fullscreen.Enabled == true' "$cfg" >/dev/null || fail "lus: fullscreen flag not set"

    # Only what is unsaid is written; the flag follows how this launch began.
    d=$(fresh lus-existing)
    cfg="$d/lus.json"
    printf '%s\n' '{"CVars":{"gOne":{"Two":9},"gFlag":0},"Window":{"Fullscreen":{"Enabled":true},"Other":1},"Extra":"keep"}' >"$cfg"
    launch "$d" ${scripts.lus} cfg="$cfg"
    jq -e '.CVars.gOne.Two == 9 and .CVars.gFlag == 0 and .CVars.gBar == 3
           and .Window.Fullscreen.Enabled == false and .Window.Other == 1 and .Extra == "keep"' "$cfg" >/dev/null ||
      { fail "lus: existing file"; cat "$cfg" >&2; }
    [ ! -e "$cfg.gotg-tmp" ] || fail "lus: left its temp file"

    # A settings file jq cannot read is left as it was, with no litter.
    d=$(fresh lus-broken)
    cfg="$d/lus.json"
    printf 'not json\n' >"$cfg"
    launch "$d" ${scripts.lus} cfg="$cfg"
    [ "$(cat "$cfg")" = 'not json' ] || fail "lus: an unreadable file was replaced"
    [ ! -e "$cfg.gotg-tmp" ] || fail "lus: left its temp file after jq failed"

    echo "== switch.nix"
    # The first-run branch (generate a config by starting Ryujinx) is skipped
    # by there being a config; the register branch by there being no install.
    d=$(fresh switch-desktop)
    launch "$d" ${scripts.switch} gotg_fullscreen=1
    config "$d" '.update_checker_type == "Off" and .show_confirm_exit == false and .start_fullscreen == true
                 and .ignore_missing_services == true and .docked_mode == true and .dram_size == 7'
    d=$(fresh switch-windowed)
    launch "$d" ${scripts.switch}
    config "$d" '.start_fullscreen == false'
    # A Deck: handheld unless a television is on it, and the console's 4 GiB.
    d=$(fresh switch-deck)
    launch "$d" ${scripts.switch} GOTG_MACHINE=deck
    config "$d" '.docked_mode == false and .dram_size == 0 and .ignore_missing_services == true'
    d=$(fresh switch-deck-dock)
    launch "$d" ${scripts.switch} GOTG_MACHINE=deck GOTG_EXTERNAL_DISPLAY=1
    config "$d" '.docked_mode == true and .dram_size == 0'
    # Pinned on every launch, not seeded once: a config that drifted is put back.
    launch "$d" ${scripts.switch}
    config "$d" '.update_checker_type == "Off" and .dram_size == 0'

    echo "== paperboat.nix"
    # The archive and its stamp are there, so the extraction is not entered.
    boat() {
      d=$(fresh "$1")
      mkdir -p "$d/state/boat"
      touch "$d/state/boat/pm64.o2r"
      printf '%s' 1.0 >"$d/state/boat/.gotg-archive-version"
      echo "$d"
    }
    # A pack in the bundle is linked, not copied; a second launch keeps it.
    d=$(boat boat-pack)
    mkdir -p "$d/install/extras"
    echo hd >"$d/install/extras/mod_refolded-paperboat-hd.o2r"
    launch "$d" ${scripts.paperboat} install="$d/install"
    hd="$d/state/boat/paperboat-hd.o2r"
    [ -L "$hd" ] && [ "$(readlink "$hd")" = "$d/install/extras/mod_refolded-paperboat-hd.o2r" ] ||
      fail "paperboat: the pack is not linked to the bundle's"
    launch "$d" ${scripts.paperboat} install="$d/install"
    [ "$(cat "$hd")" = hd ] || fail "paperboat: the link did not survive a second launch"
    alt() { jq -r '.CVars.gEnhancements.Mods.AlternateAssets' "$1/state/boat/paperboat.cfg.json"; }
    [ "$(alt "$d")" = 1 ] || fail "paperboat: a pack's alt assets are not on"
    # Switched off by the player: the same pack leaves it; a new pack turns it on.
    jq '.CVars.gEnhancements.Mods.AlternateAssets = 0' "$d/state/boat/paperboat.cfg.json" >"$d/off" && mv "$d/off" "$d/state/boat/paperboat.cfg.json"
    launch "$d" ${scripts.paperboat} install="$d/install"
    [ "$(alt "$d")" = 0 ] || fail "paperboat: the same pack overrode a player's alt assets"
    rm "$d/install/extras/mod_refolded-paperboat-hd.o2r"
    echo hd2 >"$d/install/extras/mod_refolded-4k-paperboat-hd.o2r"
    launch "$d" ${scripts.paperboat} install="$d/install"
    [ "$(cat "$hd")" = hd2 ] && [ "$(alt "$d")" = 1 ] || fail "paperboat: a new pack did not turn alt assets on"
    # No pack: a link whose bundle is gone goes, a plain install changes nothing.
    d=$(boat boat-dangling)
    ln -s "$d/install/extras/gone.o2r" "$d/state/boat/paperboat-hd.o2r"
    launch "$d" ${scripts.paperboat} install="$d/install"
    [ ! -e "$d/state/boat/paperboat-hd.o2r" ] && [ ! -L "$d/state/boat/paperboat-hd.o2r" ] ||
      fail "paperboat: a dangling link was left"
    # A regular file the stopgap fetched is the player's pack until a bundle brings one.
    d=$(boat boat-stopgap)
    echo stopgap >"$d/state/boat/paperboat-hd.o2r"
    launch "$d" ${scripts.paperboat}
    [ ! -L "$d/state/boat/paperboat-hd.o2r" ] && [ "$(cat "$d/state/boat/paperboat-hd.o2r")" = stopgap ] ||
      fail "paperboat: the stopgap's file was touched"

    echo "== 3ds.nix"
    # The renderer is the host's to name (the cluster: Vulkan, as its Xwayland
    # has no GLX); unnamed, Azahar's own choice is left alone.
    renderer() { grep -x 'graphics_api=[0-9]' "$1/config/azahar-emu/qt-config.ini" || true; }
    d=$(fresh 3ds-vulkan)
    mkdir -p "$d/state"
    launch "$d" ${scripts.threeds} target=game.3ds GOTG_AZAHAR_RENDERER=vulkan
    [ "$(renderer "$d")" = graphics_api=2 ] || fail "3ds: GOTG_AZAHAR_RENDERER=vulkan did not pick Vulkan"
    has "$d/config/azahar-emu/qt-config.ini" 'graphics_api\default=false'
    launch "$d" ${scripts.threeds} target=game.3ds
    [ "$(renderer "$d")" = graphics_api=2 ] || fail "3ds: an unnamed renderer changed the file"
    d=$(fresh 3ds-default)
    mkdir -p "$d/state"
    launch "$d" ${scripts.threeds} target=game.3ds
    [ -z "$(renderer "$d")" ] || fail "3ds: a renderer was picked that nobody named"


    echo "== Animal Crossing, 0.9.3 to Nookery 1.0"
    # The 0.9.3 layout: the town under acgc/save, its 1.4GB ISO and a Wine prefix.
    acgc() {
      d=$(fresh "$1")
      mkdir -p "$d/state/acgc/save/card_a" "$d/state/acgc/save/card_b" "$d/state/acgc/rom" "$d/state/prefix/drive_c"
      echo town >"$d/state/acgc/save/card_a/DobutsunomoriP_MURA.gci"
      echo visit >"$d/state/acgc/save/card_b/other.gci"
      echo "[Keys]" >"$d/state/acgc/keybindings.ini"
      echo iso >"$d/state/acgc/rom/animal_crossing.iso"
      echo "$d"
    }
    d=$(acgc ac-upgrade)
    launch "$d" ${scripts.animalCrossing}
    for f in save/card_a/DobutsunomoriP_MURA.gci save/card_b/other.gci keybindings.ini; do
      cmp -s "$d/state/acgc/$f" "$d/state/nookery/$f" || fail "ac: $f was not copied to nookery/"
    done
    [ "$(cat "$d/state/acgc/save/card_a/DobutsunomoriP_MURA.gci")" = town ] || fail "ac: the 0.9.3 save was touched"
    [ ! -e "$d/state/acgc/rom" ] && [ ! -e "$d/state/prefix" ] || fail "ac: the ISO or the Wine prefix is still there"
    jq -e '."video.windowMode" == 0 and ."input.allowBackgroundInput"' "$d/state/nookery/config.json" >/dev/null ||
      fail "ac: windowed launch did not say so, or background input was not asked for"
    # 1.0 has saved since: never copied over, whatever acgc/ holds.
    echo converted >"$d/state/nookery/save/card_a/DobutsunomoriP_MURA.gci"
    echo '{"version": 3, "video.vsync": false}' >"$d/state/nookery/config.json"
    launch "$d" ${scripts.animalCrossing} gotg_fullscreen=--fullscreen SDL_JOYSTICK_ALLOW_BACKGROUND_EVENTS=1
    [ "$(cat "$d/state/nookery/save/card_a/DobutsunomoriP_MURA.gci")" = converted ] || fail "ac: a 1.0 save was overwritten"
    grep -q "first 1.0 run" "$d/stderr" && fail "ac: copied the 0.9.3 saves a second time"
    jq -e '."video.windowMode" == 1 and ."video.vsync" == false and .version == 3
      and (."input.allowBackgroundInput" | not)' "$d/state/nookery/config.json" >/dev/null ||
      fail "ac: full screen was not set, the rest of config.json was lost, or aurora is still asked for the hint danstick's SDL env sets"
    # A machine that never ran 0.9.3: nothing to copy.
    d=$(fresh ac-new)
    mkdir -p "$d/state"
    launch "$d" ${scripts.animalCrossing}
    [ ! -e "$d/state/nookery/save" ] || fail "ac: made a save dir from nothing"
    d=$(fresh ac-new-under-danstick)
    mkdir -p "$d/state"
    launch "$d" ${scripts.animalCrossing} SDL_JOYSTICK_ALLOW_BACKGROUND_EVENTS=1
    jq -e '."input.allowBackgroundInput" | not' "$d/state/nookery/config.json" >/dev/null ||
      fail "ac: a first launch under danstick still asks aurora for background input"
    # The HD pack: a zip in the bundle's extras, unpacked once beside the player's own.
    d=$(fresh ac-hd)
    mkdir -p "$d/state/nookery/texture_pack/mine" "$d/install/extras" "$d/pack/GAF/NPCs"
    echo mine >"$d/state/nookery/texture_pack/mine/tex1_8x8_a.dds"
    echo v25 >"$d/pack/GAF/NPCs/tex1_32x32_b.dds"
    (cd "$d/pack" && zip -qr "$d/install/extras/mod_v25-ACHD_V25.zip" GAF)
    launch "$d" ${scripts.animalCrossing} install="$d/install"
    hd="$d/state/nookery/texture_pack/gotg-hd"
    [ "$(cat "$hd/GAF/NPCs/tex1_32x32_b.dds" 2>/dev/null)" = v25 ] || fail "ac: the HD pack was not unpacked"
    grep -q 'unpacking the HD texture pack' "$d/stderr" || fail "ac: the first unpack said nothing"
    launch "$d" ${scripts.animalCrossing} install="$d/install"
    grep -q 'unpacking' "$d/stderr" && fail "ac: the HD pack was unpacked again on the second launch"
    # A newer release, topped up beside the old one, replaces its folder whole.
    echo v26 >"$d/pack/GAF/NPCs/tex1_32x32_c.dds"
    rm "$d/pack/GAF/NPCs/tex1_32x32_b.dds"
    (cd "$d/pack" && zip -qr "$d/install/extras/mod_v26-ACHD_V26.zip" GAF)
    launch "$d" ${scripts.animalCrossing} install="$d/install"
    [ -e "$hd/GAF/NPCs/tex1_32x32_c.dds" ] && [ ! -e "$hd/GAF/NPCs/tex1_32x32_b.dds" ] ||
      fail "ac: a new HD release did not replace the old one"
    # A bundle with no pack left: the folder goes; the player's own stays.
    rm "$d/install/extras/"*.zip
    launch "$d" ${scripts.animalCrossing} install="$d/install"
    [ ! -e "$hd" ] && [ ! -e "$d/state/nookery/.gotg-hd-pack" ] || fail "ac: a removed HD pack is still unpacked"
    [ "$(cat "$d/state/nookery/texture_pack/mine/tex1_8x8_a.dds")" = mine ] || fail "ac: the player's own textures were touched"

    echo "== PCSX2's stats and frame queue"
    d=$(fresh ps2)
    mkdir -p "$d/config/PCSX2/inis"
    ini="$d/config/PCSX2/inis/PCSX2.ini"
    printf '%s\n' "[EmuCore/GS]" "OsdShowSpeed = true" "VsyncQueueSize = 4" >"$ini"
    # Unset, what PCSX2's own menu set is left alone.
    launch "$d" ${scripts.ps2}
    has "$ini" 'OsdShowSpeed = true'
    has "$ini" 'VsyncQueueSize = 4'
    grep -q 'OsdShowFPS' "$ini" && fail "ps2: an unset switch wrote OsdShowFPS"
    launch "$d" ${scripts.ps2} GOTG_PCSX2_STATS=1 GOTG_PCSX2_FRAME_QUEUE=1
    for k in OsdShowSpeed OsdShowFPS OsdShowCPU OsdShowGPU OsdShowFrameTimes; do
      has "$ini" "$k = true"
    done
    has "$ini" 'VsyncQueueSize = 1'
    [ "$(grep -c '^VsyncQueueSize' "$ini")" = 1 ] || fail "ps2: VsyncQueueSize written twice"
    [ "$(grep -c '^\[EmuCore/GS\]' "$ini")" = 1 ] || fail "ps2: [EmuCore/GS] written twice"
    has "$ini" 'LoadStateFromSlot8 = Keyboard/F8'
    # The launch after a trial undoes it, once.
    launch "$d" ${scripts.ps2}
    has "$ini" 'OsdShowFrameTimes = false'
    has "$ini" 'VsyncQueueSize = 2'
    sed -i 's/^VsyncQueueSize = 2/VsyncQueueSize = 3/' "$ini"
    launch "$d" ${scripts.ps2}
    has "$ini" 'VsyncQueueSize = 3'
    # A queue PCSX2 would not take is ignored, and says so.
    launch "$d" ${scripts.ps2} GOTG_PCSX2_FRAME_QUEUE=0
    has "$ini" 'VsyncQueueSize = 3'
    has "$d/stderr" 'GOTG_PCSX2_FRAME_QUEUE is 1 to 5'
    grep -q 'vuThread' "$ini" && fail "ps2: MTVU set off a Deck"
    # Off a Deck, an MTVU trial is undone once the switch is gone.
    launch "$d" ${scripts.ps2} GOTG_PCSX2_MTVU=1
    has "$ini" 'vuThread = true'
    launch "$d" ${scripts.ps2}
    has "$ini" 'vuThread = false'
    sed -i '/^vuThread/d' "$ini"

    echo "== PCSX2's Deck defaults"
    launch "$d" ${scripts.ps2} GOTG_MACHINE=deck
    has "$ini" 'VsyncQueueSize = 1'
    has "$ini" 'vuThread = true'
    launch "$d" ${scripts.ps2} GOTG_MACHINE=deck GOTG_PCSX2_FRAME_QUEUE=3
    has "$ini" 'VsyncQueueSize = 3'
    # The trial over, the Deck's 1 rather than PCSX2's 2.
    launch "$d" ${scripts.ps2} GOTG_MACHINE=deck
    has "$ini" 'VsyncQueueSize = 1'
    launch "$d" ${scripts.ps2} GOTG_MACHINE=deck GOTG_PCSX2_FRAME_QUEUE=9
    has "$ini" 'VsyncQueueSize = 1'
    [ "$(grep -c '^vuThread' "$ini")" = 1 ] || fail "ps2: vuThread written twice"
    # MTVU off for one launch, for a game the database misses.
    launch "$d" ${scripts.ps2} GOTG_MACHINE=deck GOTG_PCSX2_MTVU=0
    has "$ini" 'vuThread = false'
    launch "$d" ${scripts.ps2} GOTG_MACHINE=deck
    has "$ini" 'vuThread = true'
    launch "$d" ${scripts.ps2} GOTG_MACHINE=deck GOTG_PCSX2_MTVU=yes
    has "$ini" 'vuThread = true'
    has "$d/stderr" 'GOTG_PCSX2_MTVU is 0 or 1'
    [ -z "$failed" ] || exit 1
    touch $out
  ''
