# CrashWOC: NuWorld (pkgs/crashwoc) as a `.pc` PS2 variant. It imports an ISO or
# bin/cue, not the CHD the recipe keeps, so the first run makes an ISO, has the
# port import it into {state}/assets and deletes the ISO.
{ pkgs }:
{
  crashwocPort =
    {
      emulator,
      chdman ? "${pkgs.mame-tools}/bin/chdman",
      awk ? "${pkgs.gawk}/bin/awk",
      previews ? "${emulator}/share/crashwoc/previews",
    }:
    let
      exe = "${emulator}/bin/NuWorld";
    in
    {
      inherit emulator;
      bin = "NuWorld";
      nativePort = true;
      configurable = false;
      isolate = true;
      keys = null;
      padEmulator = null;
      saveStates = null;
      legacyPaths = [ ];

      args = [
        "--data-dir"
        "{state}/user"
      ];

      # Upstream's switch for a launcher that does the updating: no update
      # check, and no "update" row in its menus.
      env.RECOMPLAUNCHER = "1";

      # NuWorld checks every file against its manifest for PAL 1.03/2.01 and
      # USA 1.00/1.01, so a wrong or bad disc fails with its own reason. The
      # files are the disc's, not the port's, so a release bump keeps them.
      preLaunch = ''
        assets="''${state:?}/assets"
        stamp="$assets/.gotg-crashwoc"
        if [ "$(cat "$stamp" 2>/dev/null)" != 1 ]; then
          echo "first run: importing Crash from $target (441 MB kept, about 540 MB more while it runs, once)" >&2
          rm -rf "''${assets:?}"
          mkdir -p "$assets/iso"
          # `gotg uninstall` removes a tree carrying this; saves live in user/.
          touch "$assets/.gotg-derived"
          # The catalog's CHD is a CD (this disc is) or a DVD, by how it was made.
          # extractdvd "succeeds" on a CD and writes raw frames: the first real
          # run failed on exactly that. NuWorld reads a CD's bin/cue as it is.
          if ! info="$(${chdman} info -i "$target")"; then
            disc=
          elif [[ "$info" == *"Tag='DVD '"* ]]; then
            disc="$assets/iso/disc.iso"
            ${chdman} extractdvd -i "$target" -o "$disc" >&2 || disc=
          elif [[ "$info" =~ Tag=\'(CHT2|CHTR|CHCD)\' ]]; then
            disc="$assets/iso/disc.cue"
            ${chdman} extractcd -i "$target" -o "$disc" -ob "$assets/iso/disc.bin" >&2 || disc=
          else
            echo "gotg: $target is neither a CD nor a DVD CHD" >&2
            disc=
          fi
          if [ -z "$disc" ] \
            || ! ${exe} --data-dir "$assets" --import "$disc" >&2 \
            || [ ! -f "$assets/disc/.nuworld-disc" ]; then
            rm -rf "''${assets:?}"
            echo "gotg: could not import Crash (see the reason above; it needs SLUS-20238 v1.00/v1.01 or SLES-50386); nothing was kept, the next launch tries again" >&2
            exit 1
          fi
          rm -rf "''${assets:?}/iso"
          echo 1 >"$stamp"
        fi

        user="$state/user"
        mkdir -p "$user"
        # Relative, so QA's linked copy of assets/ resolves too. A disc the
        # player imported in the game's own menu is a real folder and stays.
        if [ -L "$user/disc" ] || [ ! -e "$user/disc" ]; then
          ln -sfn ../assets/disc "$user/disc"
        fi

        # NuWorld fetches each picture its table names and this folder lacks,
        # every launch, with no switch. Links to the package's copies (stat
        # follows them; a fetch would replace the link, not the store file).
        # A picture the player put here stays.
        mkdir -p "$user/previews"
        for pic in ${previews}/*.png; do
          link="$user/previews/''${pic##*/}"
          if [ -L "$link" ] || [ ! -e "$link" ]; then
            ln -sfn "$pic" "$link"
          fi
        done

        # The window mode lives only in settings.toml; the port keeps keys it
        # does not know when it saves the file. Discord presence (a local
        # socket) starts off; a player who turns it on keeps it on.
        mode=windowed
        [ -z "''${gotg_fullscreen:-}" ] || mode=borderless
        settings="$user/settings.toml"
        [ -f "$settings" ] || printf 'version = 2\n' >"$settings"
        ${awk} -v mode="$mode" '
          function put() { print "window = \"" mode "\""; done = 1 }
          function quiet() { print "enabled = false"; discord_set = 1 }
          /^\[/ {
            if (video && !done) put()
            if (discord && !discord_set) quiet()
            video = ($0 == "[video]"); discord = ($0 == "[discord]")
          }
          video && /^window[ \t]*=/ { if (!done) put(); next }
          discord && /^enabled[ \t]*=/ { discord_set = 1 }
          { print }
          END {
            if (video && !done) put()
            if (discord && !discord_set) quiet()
            if (!done) { print "\n[video]"; put() }
            if (!discord_set) { print "\n[discord]"; quiet() }
          }
        ' "$settings" >"$settings.gotg" && mv "$settings.gotg" "$settings"
      '';

      saves = [
        "user/saves/**"
        "user/profiles/**"
      ];
      saveSettings = [ "user/settings.toml" ];
    };
}
