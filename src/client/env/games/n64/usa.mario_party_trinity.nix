# Mario Party Trinity: Recompiled -- every board and minigame of Mario Party 1,
# 2 and 3 as one game, on the N64Recomp/RT64 stack. A composite catalog entry
# (src/gotg/indexer/composites.yaml): it has no file of its own, and the three
# games below are its `requires`, fetched by the client beside it.
#
# The port stores each ROM as `<game_id>.z64` beside its settings and asks for
# nothing once all three are there (upstream src/launcher.cpp, `stored_path`).
{
  pkgs,
  lib,
  helpers,
  gotgPkgs,
  ...
}:
let
  dir = "MarioPartyTrinityRecompiled";
  # The USA 1.0 dumps upstream accepts, by the SHA-1 of the big-endian .z64.
  games = [
    {
      game = "n64/usa.mario_party";
      name = "Mario Party";
      stored = "marioparty.n64.us.1.0.z64";
      sha1 = "1159bd56730094bfc71be30113e1cfc8bacf34f3";
    }
    {
      game = "n64/usa.mario_party_2";
      name = "Mario Party 2";
      stored = "marioparty2.n64.us.1.0.z64";
      sha1 = "166eda1c05670d337e2c3f15a5db528ae1e5d6e3";
    }
    {
      game = "n64/usa.mario_party_3";
      name = "Mario Party 3";
      stored = "marioparty3.n64.us.1.0.z64";
      sha1 = "6beb80ff822b96bcf85dcdb512e8b2b7969d8259";
    }
  ];
  requiresVar =
    game:
    "GOTG_GAME_"
    + lib.toUpper (
      lib.concatStrings (
        map (c: if builtins.match "[A-Za-z0-9]" c != null then c else "_") (lib.stringToCharacters game)
      )
    );
  port = helpers.recompPort {
    emulator = gotgPkgs.mariopartytrinityrecomp;
    bin = "MarioPartyTrinityRecompiled";
    inherit dir;
  };
in
port
// {
  title = "Mario Party Trinity";
  requires = map (g: {
    inherit (g) game;
    expect = "the US 1.0 ROM, z64 SHA-1 ${g.sha1}";
  }) games;
  # Nothing of its own to fetch or unpack: the target is an empty directory.
  recipes = port.recipes // {
    composite = [ ];
  };
  path = port.path ++ [
    pkgs.binutils
    pkgs.coreutils
  ];

  preLaunch = ''
    export HOME="$state"
    config="$state/.config/${dir}"
    mkdir -p "$config"

    # One library file to a big-endian ROM at $2, refused unless its SHA-1 is $4.
    # A copy, never a link: the port deletes a stored ROM it does not like.
    gotg_trinity_rom() {
      local src="$1" out="$2" name="$3" want="$4" tmp magic sum
      tmp="$out.part"
      case "$src" in
        *.zip) unzip -p "$src" "$(unzip -Z1 "$src" | head -n 1)" >"$tmp" ;;
        *) cp -f "$src" "$tmp" ;;
      esac
      magic="$(od -An -tx1 -N4 "$tmp" | tr -d ' \n')"
      case "$magic" in
        37804012) objcopy -I binary -O binary --reverse-bytes=2 "$tmp" "$tmp.be" && mv -f "$tmp.be" "$tmp" ;;
        40123780) objcopy -I binary -O binary --reverse-bytes=4 "$tmp" "$tmp.be" && mv -f "$tmp.be" "$tmp" ;;
      esac
      sum="$(sha1sum <"$tmp")"
      sum="''${sum%% *}"
      if [ "$sum" != "$want" ]; then
        rm -f "$tmp"
        echo "Mario Party Trinity needs $name, the US 1.0 ROM (z64 SHA-1 $want); $src is not it (SHA-1 $sum)" >&2
        exit 1
      fi
      mv -f "$tmp" "$out"
    }

    ${lib.concatMapStrings (g: ''
      if [ ! -f "$config/${g.stored}" ] || [ "''$${requiresVar g.game}" -nt "$config/${g.stored}" ]; then
        echo "handing the port its copy of ${g.name}" >&2
        gotg_trinity_rom "''$${requiresVar g.game}" "$config/${g.stored}" ${lib.escapeShellArg g.name} ${g.sha1}
      fi
    '') games}
  '';
}
