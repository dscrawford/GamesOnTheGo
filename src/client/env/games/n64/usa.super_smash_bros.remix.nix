# Smash Remix (`gotg play usa.super_smash_bros remix`): an xdelta on the USA .z64.
# A ROM hack, so it runs on ares, not the plain game's BattleShip port.
#
# `gotg qa` fails audio here: the title screen is silent until Start (~36s into
# a desktop run), and a longer --boot-wait cannot fix that. Listen past it.
{
  pkgs,
  lib,
  base,
  ...
}:
let
  version = "2.0.1";
  # The release zip has non-UTF-8 member names that fetchzip cannot unpack,
  # so only the patch is taken out of it.
  release = pkgs.fetchurl {
    url = "https://github.com/JSsixtyfour/smashremix/releases/download/${version}/smashremix${version}.zip";
    hash = "sha256-MK6ehVfFIU0fPD33GfAyn4/QEvJIOe3Z6Rxi+DHGnjo=";
  };
  patch = pkgs.runCommand "smashremix-${version}.xdelta" { nativeBuildInputs = [ pkgs.unzip ]; } ''
    unzip -p ${release} "smashremix${version}/patches/smashremix${version}.xdelta" >$out
  '';
  # What the release's own patcher checks the base against (.ezpatch/scripts/patch.properties).
  baseMd5 = "f7c52568a31aadf26e14dc2b6416b2ed";
  rom = "{state}/remix/smashremix.z64";
in
{
  onPlatform = true;

  title = "Super Smash Bros. (Smash Remix)";

  path = [
    pkgs.xdelta
    pkgs.unzip
  ];

  preLaunch = ''
    rom="$state/remix/smashremix.z64"
    stamp="$state/remix/patched-with"

    # Again when the base or the patch changes, so an upgrade is never shadowed.
    if [ ! -f "$rom" ] || [ "$target" -nt "$rom" ] \
      || [ "$(cat "$stamp" 2>/dev/null)" != "${patch}" ]; then
      mkdir -p "$state/remix"
      src="$target"
      case "$target" in
        *.zip)
          src="$rom.base"
          unzip -p "$target" '*.z64' >"$src" || true
          ;;
      esac
      if [ "$(md5sum "$src" | cut -d' ' -f1)" != "${baseMd5}" ]; then
        rm -f "$rom.base"
        echo "Smash Remix ${version} needs the USA Super Smash Bros. .z64 (md5 ${baseMd5}); $target is not it" >&2
        exit 1
      fi
      echo "first run: applying Smash Remix ${version}" >&2
      xdelta3 -d -f -s "$src" ${patch} "$rom.tmp"
      rm -f "$rom.base"
      mv "$rom.tmp" "$rom"
      printf '%s' "${patch}" >"$stamp"
    fi
  '';

  # Remix needs the 8MB Expansion Pak. ares defaults it on, but a person's
  # settings.bml can turn it off, and then the hack boots to a black screen.
  args = lib.concatMap (
    a: if a == "{target}" then base.expansionPakArgs ++ [ rom ] else [ a ]
  ) base.args;

  # The emulator names states after the ROM it ran, the patched one.
  saveStates = base.saveStates // {
    files = lib.replaceStrings [ "{game}" ] [ "smashremix" ] base.saveStates.files;
  };
}
