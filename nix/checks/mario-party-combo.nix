# The Mario Party combo is the right patch on the right base, in order.
#
# Neither can be run without the owner's ROMs, so what is checked is what is
# written down: the fetched BPS files are the ones whose sizes and CRCs the
# mod documents, the launcher joins MP3, MP2, MP1 in that order (the 2-game one
# MP3, MP2) and applies the patch of its own size, runs where the ROM fits
# with the Expansion Pak, names the dumps it accepts, and declares the other
# games it needs.
{ pkgs, packages }:
let
  patches = pkgs.callPackage ../../src/client/env/mods/mario-party-combo-patch.nix { };
  combo = packages.env-n64-usa_mario_party_3-combo;
  comboMp2 = packages.env-n64-usa_mario_party_3-combo-mp2;
  comboAres = packages.env-n64-usa_mario_party_3-combo-ares;
  comboMp2Ares = packages.env-n64-usa_mario_party_3-combo-mp2-ares;
in
pkgs.runCommand "check-mario-party-combo"
  {
    nativeBuildInputs = [
      pkgs.flips
      pkgs.gnugrep
      pkgs.jq
    ];
  }
  ''
    export HOME=$TMPDIR FONTCONFIG_FILE=/dev/null
    fail() { echo "FAIL: $*" >&2; exit 1; }

    # The patch is version ${patches.version}'s, whose source is the bases joined.
    for want in "${patches.combo} 0x6000000 0161a79f" "${patches."combo-mp2"} 0x4000000 7934568a"; do
      set -- $want
      info="$(flips --info "$1" 2>&1)" || fail "flips cannot read $1"
      echo "$info" | grep -q "Input ROM: $(($2)) bytes, CRC32 ''${3^^}" || fail "$1 is not the patch for that base: $info"
    done

    # The order the bases are joined in: the launcher's own text.
    order() { grep -o 'cat "\$work/[a-z0-9]*"' "$1/bin/gotg-play" | sed 's,.*work/,,;s,",,' | tr '\n' ' '; }
    # Every cut runs on ares with the Expansion Pak, by default or as "-ares".
    for env in ${combo} ${comboAres} ${comboMp2Ares}; do
      grep -q 'Nintendo64/ExpansionPak=true' $(readlink -f $env/bin/gotg-play) || fail "$env: not ares with the Expansion Pak"
    done
    # The 3-game ROM (96 MiB) is over mupen64plus' 64 MiB, so it stays on
    # ares and says why; "-ares" is the same environment.
    grep -q 'runs on ares: its 96 MiB ROM' $(readlink -f ${combo}/bin/gotg-play) || fail "combo does not say why it runs on ares"
    [ "$(readlink -f ${combo})" = "$(readlink -f ${comboAres})" ] || fail "combo-ares is not combo"
    # The 2-game one (64 MiB) is RetroArch's, with the Expansion Pak; the
    # 16 Kbit EEPROM is the patched header's, which mupen64plus reads.
    gp=$(readlink -f ${comboMp2}/bin/gotg-play)
    grep -q 'mupen64plus_next_libretro.so' "$gp" || fail "combo-mp2 is not on RetroArch"
    ! grep -q 'runs on ares' "$gp" || fail "combo-mp2 still says it runs on ares"
    for opts in $(grep -o '/nix/store/[^ ]*core-options-n64-[a-z]*.cfg' "$gp" | sort -u); do
      grep -qx 'mupen64plus-ForceDisableExtraMem = "False"' "$opts" || fail "combo-mp2: $opts drops the Expansion Pak"
    done
    [ "$(order $(readlink -f ${combo}))" = 'mp3 mp2 mp1 ' ] || fail "combo base order: $(order $(readlink -f ${combo}))"
    [ "$(order $(readlink -f ${comboMp2}))" = 'mp3 mp2 ' ] || fail "combo-mp2 base order: $(order $(readlink -f ${comboMp2}))"

    grep -q "${patches.combo}" $(readlink -f ${combo}/bin/gotg-play) || fail "combo does not apply mp3-mp2-mp1-combo.bps"
    grep -q "${patches."combo-mp2"}" $(readlink -f ${comboMp2}/bin/gotg-play) || fail "combo-mp2 does not apply mp3-mp2-combo.bps"

    for md5 in 76a8bbc81bc2060ec99c9645867237cc 224686fcc5de97850cffa5d92784c327 \
               04840612a35ece222afdb2dfbf926409 ba248c51cfac5cdecc9202772b1e1f73 \
               8bc2712139fbf0c56c8ea835802c52dc 20d59c3862187c651fb311983b7b8a5c; do
      grep -q $md5 $(readlink -f ${combo}/bin/gotg-play) || fail "combo does not know MD5 $md5"
    done

    [ "$(jq -c 'map(.game)' ${combo}/share/gotg/requires.json)" = '["n64/usa.mario_party_2","n64/usa.mario_party"]' ] || fail "combo requires"
    [ "$(jq -c 'map(.game)' ${comboMp2}/share/gotg/requires.json)" = '["n64/usa.mario_party_2"]' ] || fail "combo-mp2 requires"
    touch $out
  ''
