# Mother 3 in English: `gotg play jpn.mother_3 english`.
#
# The fan translation (v1.3, mother3.fobby.net) ships only as a UPS patch on
# the Japanese cartridge, so it is applied at launch to the ROM the catalog
# already serves. The patch carries the base's CRC (42ac9cb9); a different
# dump is refused rather than patched into a game that crashes mid-chapter.
{
  pkgs,
  base,
  ...
}:
let
  version = "1.3";

  translation = pkgs.fetchzip {
    url = "https://mother3.fobby.net/MOTHER3_EarthBound2_English_v${version}.zip";
    # Two top-level directories: the release and a __MACOSX litter.
    stripRoot = false;
    hash = "sha256-j1HFtxxdKGcZH6ow2jkFgE6KOA2dw1yQg5HtL4cwbbU=";
  };
in
{
  # The patched ROM saves under its own name, so its files are its own.
  isolate = true;

  title = "Mother 3 (English)";

  path = [ pkgs.ups ];

  preLaunch = ''
    rom="$state/english/mother3.gba"

    # Again when the base is replaced, so a re-download is never shadowed.
    if [ ! -f "$rom" ] || [ "$target" -nt "$rom" ]; then
      mkdir -p "$state/english"
      if ! ups apply --base "$target" --patch ${translation}/MOTHER3_EarthBound2_English_v${version}/mother3.ups --output "$rom.tmp" 2>/dev/null; then
        rm -f "$rom.tmp"
        echo "Mother 3 English v${version} needs the Japanese ROM (CRC32 42ac9cb9); $target is not it" >&2
        exit 1
      fi
      mv "$rom.tmp" "$rom"
    fi
  '';

  args = map (a: if a == "{target}" then "{state}/english/mother3.gba" else a) base.args;

  inherit (base) saves saveExcludes;
}
