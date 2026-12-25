# Mario Party Trinity: the port links, the environment asks for the three games
# and the composite handler, and its preLaunch stores each ROM under the name the
# port looks for, refusing a dump that is not the US 1.0 one. No ROM is here, so
# the refusal is what runs: a byteswapped stand-in for each game.
{ pkgs, packages }:
let
  env = packages.env-n64-usa_mario_party_trinity;
  port = packages.mariopartytrinityrecomp;
  game = import ../../src/client/env/games/n64/usa.mario_party_trinity.nix {
    inherit pkgs;
    inherit (pkgs) lib;
    helpers = import ../../src/client/env/machinery/helpers.nix {
      inherit pkgs;
      inherit (pkgs) lib;
    };
    gotgPkgs.mariopartytrinityrecomp = port;
  };
in
pkgs.runCommand "check-mario-party-trinity"
  {
    nativeBuildInputs = [
      pkgs.jq
      pkgs.glibc.bin
      pkgs.binutils
      pkgs.unzip
      pkgs.zip
    ];
    preLaunch = game.preLaunch;
    passAsFile = [ "preLaunch" ];
  }
  ''
    fail() { echo "FAIL: $*" >&2; exit 1; }

    missing="$(ldd ${port}/share/mariopartytrinityrecomp/MarioPartyTrinityRecompiled | grep 'not found' || true)"
    [ -z "$missing" ] || fail "unresolved: $missing"

    [ "$(jq -c 'map(.game)' ${env}/share/gotg/requires.json)" = \
      '["n64/usa.mario_party","n64/usa.mario_party_2","n64/usa.mario_party_3"]' ] || fail "requires"
    jq -e '.handlers | index("composite")' ${env}/share/gotg/recipe.json >/dev/null || fail "no composite recipe"
    [ -e ${env}/share/gotg/native-port ] || fail "not marked a native port"

    # $1: a stored name the port reads; $2: the game whose stand-in is refused.
    refuses() {
      root="$TMPDIR/$1"
      mkdir -p "$root/state" "$root/roms"
      for g in MARIO_PARTY MARIO_PARTY_2 MARIO_PARTY_3; do
        printf '\x37\x80\x40\x12not-a-real-rom' >"$root/roms/$g.v64"
        export GOTG_GAME_N64_USA_$g="$root/roms/$g.v64"
      done
      ( cd "$root/roms" && zip -q MARIO_PARTY.zip MARIO_PARTY.v64 )
      export GOTG_GAME_N64_USA_MARIO_PARTY="$root/roms/MARIO_PARTY.zip"
      # The games before $2 are already stored, newer than their dumps.
      config="$root/state/.config/MarioPartyTrinityRecompiled"
      mkdir -p "$config"
      for stored in "''${@:3}"; do echo kept >"$config/$stored"; touch -d tomorrow "$config/$stored"; done
      said="$( (set -euo pipefail; state="$root/state"; source "$preLaunchPath") 2>&1)" && fail "$2: accepted a stand-in"
      [[ "$said" == *"needs $2, the US 1.0 ROM"* ]] || fail "$2: said $said"
      [ ! -e "$config/$1" ] || fail "$2: stored the stand-in as $1"
      for stored in "''${@:3}"; do [ "$(cat "$config/$stored")" = kept ] || fail "$2: rewrote $stored"; done
    }
    refuses marioparty.n64.us.1.0.z64 "Mario Party"
    refuses marioparty2.n64.us.1.0.z64 "Mario Party 2" marioparty.n64.us.1.0.z64
    refuses marioparty3.n64.us.1.0.z64 "Mario Party 3" marioparty.n64.us.1.0.z64 marioparty2.n64.us.1.0.z64
    touch $out
  ''
