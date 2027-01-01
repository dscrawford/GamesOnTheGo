# OpenGOAL's Jak ports (pkgs/opengoal) as `.pc` PS2 variants: the first launch turns
# the CHD back into an ISO, then extractor unpacks, decompiles and compiles it into
# {state}/assets/data, the copy of upstream's data/ that gk runs from.
{ pkgs, lib }:
{
  opengoalPort =
    {
      emulator,
      # jak1, jak2 or jak3: extractor's and gk's --game.
      game,
      chdman ? "${pkgs.mame-tools}/bin/chdman",
    }:
    {
      inherit emulator;
      bin = "gk";
      nativePort = true;
      firstRunSetup = true;
      configurable = false;
      # Saves and settings land in {state}/config/OpenGOAL/<game>, not ~/.config.
      isolate = true;
      # PCSX2's, which a port has no use for.
      keys = null;
      padEmulator = null;
      saveStates = null;
      legacyPaths = [ ];

      # -boot is retail mode: without it the kernel runs code sent to its
      # debug port, which gk opens on every interface.
      args = [
        "--proj-path"
        "{state}/assets/data"
        "--game"
        game
        "--"
        "-boot"
        "-fakeiso"
      ];

      # Rebuilt, never kept beside an old copy, when the port moves: the compiled
      # game is this release's code. The stamp is written only after a whole run.
      # A PS2 disc is a CD or a DVD, and extractdvd "succeeds" on a CD's CHD with
      # an image no ISO reader takes: the CHD's own track type decides.
      preLaunch = ''
        gotg_opengoal_iso() {
          local info
          info="$(${chdman} info -i "$target")" || return 1
          case "$info" in
            *"Tag='DVD "*) ${chdman} extractdvd -i "$target" -o "$iso" ;;
            *"Tag='CHT2'"* | *"Tag='CHTR'"* | *"Tag='CHCD'"*)
              ${chdman} extractcd -i "$target" -o "$assets/disc.cue" -ob "$assets/disc.bin" \
                && ${pkgs.python3.interpreter} -I ${./cd-iso.py} "$assets/disc.cue" "$iso" \
                && rm -f "$assets/disc.cue" "$assets/disc.bin"
              ;;
            *)
              echo "gotg: $target is neither a CD nor a DVD image" >&2
              return 1
              ;;
          esac
        }
        assets="''${state:?}/assets"
        stamp="$assets/.gotg-opengoal"
        if [ "$(cat "$stamp" 2>/dev/null)" != ${emulator.version} ]; then
          echo "first run: extracting, decompiling and compiling ${game} from $target (minutes, once per release)" >&2
          gotg_preparing "Extracting and compiling the game (minutes, once)"
          rm -rf "''${assets:?}"
          mkdir -p "$assets"
          # `gotg uninstall` removes a tree carrying this; saves live in config/.
          touch "$assets/.gotg-derived"
          cp -r --no-preserve=mode ${emulator}/share/opengoal/data "$assets/data"
          iso="$assets/disc.iso"
          # --validate refuses a disc whose serial and file hashes upstream does not list.
          if ! gotg_opengoal_iso ||
            ! ${emulator}/bin/extractor "$iso" --extract --validate --decompile --compile \
              --proj-path "$assets/data" --game ${game}; then
            # Only a copy of the reason already on stderr, and absent when the
            # disc failed before the extractor ran; the launch fails either way.
            cat "$assets"/data/log/extractor*.log >"$state/extractor-failed.log" 2>/dev/null || true
            rm -rf "''${assets:?}"
            echo "gotg: could not build ${game} from the disc (see the reason above, or $state/extractor-failed.log); nothing was kept, the next launch tries again" >&2
            exit 1
          fi
          # gk reads only data/out; the ISO, its unpacked files and the decompiler's
          # output are gigabytes it never opens.
          rm -rf "''${iso:?}" "''${assets:?}/data/iso_data" "''${assets:?}/data/decompiler_out"
          rm -f "$state/extractor-failed.log"
          echo ${emulator.version} >"$stamp"
        fi
      '';

      saves = [
        "config/OpenGOAL/${game}/saves/**"
        "config/OpenGOAL/${game}/settings/**"
      ];
    };
}
