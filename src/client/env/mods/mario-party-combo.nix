# Rainchus' Mp3-Combination: Mario Party 3, 2 and 1 (or just 3 and 2) in one ROM.
#
# The mod's own patcher concatenates the big-endian US ROMs, MP3 first, and
# applies a BPS patch to the result. This does the same at launch, from the
# library's copies: Mario Party 3 is the game being played, the others are
# `requires` (fetched by the client, their files in the GOTG_GAME_* variables).
# Expansion Pak on and 16 Kbit EEPROM are what the mod needs of the emulator:
# the first is forced below, the second is read from the patched header.
{
  pkgs,
  base,
  variant,
  title,
  patch,
  # Games after Mario Party 3, in order.
  extra,
}:
let
  # `id`/`var` are the catalog game and its variable; md5s are the dumps the
  # mod accepts (z64, and the little-endian n64 swapped per 4 bytes).
  games = {
    mp3 = {
      name = "Mario Party 3";
      z64 = "76a8bbc81bc2060ec99c9645867237cc";
      n64 = "224686fcc5de97850cffa5d92784c327";
    };
    mp2 = {
      name = "Mario Party 2";
      game = "n64/usa.mario_party_2";
      z64 = "04840612a35ece222afdb2dfbf926409";
      n64 = "ba248c51cfac5cdecc9202772b1e1f73";
    };
    mp1 = {
      name = "Mario Party 1";
      game = "n64/usa.mario_party";
      z64 = "8bc2712139fbf0c56c8ea835802c52dc";
      n64 = "20d59c3862187c651fb311983b7b8a5c";
    };
  };
  requiresVar =
    game:
    "GOTG_GAME_"
    + pkgs.lib.toUpper (
      pkgs.lib.concatStrings (
        map (c: if builtins.match "[A-Za-z0-9]" c != null then c else "_") (
          pkgs.lib.stringToCharacters game
        )
      )
    );
  expectOf = g: "the US ROM, z64 MD5 ${g.z64} (or n64 ${g.n64})";

  requires = map (k: {
    inherit (games.${k}) game;
    expect = expectOf games.${k};
  }) extra;

  dir = "$state/${variant}";
  rom = "${dir}/mario-party-3-${variant}.z64";
  names = pkgs.lib.concatMapStringsSep ", " (k: games.${k}.name) extra;
in
{
  inherit requires title;

  # The combo's save is its own: one ROM name, its own state directory.
  isolate = true;

  path = [
    pkgs.flips
    pkgs.unzip
    pkgs.binutils
    pkgs.coreutils
  ];

  preLaunch = ''
    patch=${patch}
    rom="${rom}"
    stamp="$rom.stamp"
    sources=("$target"${pkgs.lib.concatMapStrings (k: " \"\$${requiresVar games.${k}.game}\"") extra})

    # Again when a base is replaced or the patch changes.
    fresh=1
    if [ -f "$rom" ] && [ "$(cat "$stamp" 2>/dev/null)" = "$patch" ]; then
      fresh=0
      for s in "''${sources[@]}"; do [ "$s" -nt "$rom" ] && fresh=1; done
    fi

    if [ "$fresh" = 1 ]; then
      mkdir -p "${dir}"
      work="$(mktemp -d "${dir}/work.XXXXXX")"
      trap 'rm -rf "$work"' EXIT

      # One library file to one big-endian ROM at $2, or the reason it is not
      # one: $1 is the file, $3 the game's name, $4 z64 MD5, $5 n64 MD5.
      gotg_combo_rom() {
        local src="$1" out="$2" name="$3" z64="$4" n64="$5" member sum
        case "$src" in
          *.zip)
            member="$(unzip -Z1 "$src" | head -n 1)"
            unzip -p "$src" "$member" >"$out" || true
            ;;
          *) cp "$src" "$out" ;;
        esac
        sum="$(md5sum <"$out")"; sum="''${sum%% *}"
        if [ "$sum" = "$n64" ]; then
          objcopy -I binary -O binary --reverse-bytes=4 "$out" "$out.be" && mv "$out.be" "$out"
          sum="$z64"
        fi
        if [ "$sum" != "$z64" ]; then
          echo "${title} needs $name, the US ROM (z64 MD5 $z64, or n64 $n64); $src is not it (MD5 $sum)" >&2
          exit 1
        fi
      }

      gotg_combo_rom "$target" "$work/mp3" ${
        pkgs.lib.escapeShellArgs [
          games.mp3.name
          games.mp3.z64
          games.mp3.n64
        ]
      }
      cat "$work/mp3" >"$work/base"
      ${pkgs.lib.concatMapStrings (k: ''
        gotg_combo_rom "''$${requiresVar games.${k}.game}" "$work/${k}" ${
          pkgs.lib.escapeShellArgs [
            games.${k}.name
            games.${k}.z64
            games.${k}.n64
          ]
        }
        cat "$work/${k}" >>"$work/base"
      '') extra}

      if ! flips --apply "$patch" "$work/base" "$work/out" >/dev/null 2>&1; then
        echo "${title}: the combined ROM (Mario Party 3, ${names}) does not take Mp3-Combination's patch" >&2
        exit 1
      fi
      # Its header asks the emulator for 16 Kbit EEPROM ("ED", config 0x2_);
      # without it the combo cannot save, which looks like losing progress.
      hdr="$(od -An -tx1 -j60 -N4 "$work/out" | tr -d ' \n')"
      case "$hdr" in
        4544??2?) ;;
        *)
          echo "${title}: the patched ROM does not ask for 16 Kbit EEPROM (header $hdr)" >&2
          exit 1
          ;;
      esac
      mv "$work/out" "$rom"
      echo "$patch" >"$stamp"
      rm -rf "$work"
      trap - EXIT
    fi
  '';

  # Expansion Pak (8 MB) is forced; the emulator reads the save type from the header.
  args = pkgs.lib.concatMap (
    a:
    if a == "{target}" then
      base.expansionPakArgs ++ [ "{state}/${variant}/mario-party-3-${variant}.z64" ]
    else
      [ a ]
  ) base.args;

  # github.com/Rainchus/Mp3-Combination#faq: the other games' minigames
  # crash on less accurate emulators; it names Project64 4.0's interpreter
  # and ares.
  notOn.retroarch = "Mp3-Combination's FAQ says minigames from the other Mario Parties crash on less accurate emulators, and recommends ares";

  inherit (base) saves;
  saveExcludes = base.saveExcludes or [ ];
  # The emulator names states after the ROM it ran, the patched one.
  saveStates = base.saveStates // {
    files = pkgs.lib.replaceStrings [ "{game}" ] [ "mario-party-3-${variant}" ] base.saveStates.files;
  };
}
