# Mother 3 in English (fan translation v1.3): `gotg play jpn.mother_3 english`.
# Its UPS patch is applied at launch to the Japanese ROM; it checks the base CRC itself.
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

  path = [
    pkgs.ups
    pkgs.unzip
  ];

  preLaunch = ''
    rom="$state/english/mother3.gba"

    # Again when the base is replaced, so a re-download is never shadowed.
    if [ ! -f "$rom" ] || [ "$target" -nt "$rom" ]; then
      mkdir -p "$state/english"
      # The library ships the ROM zipped; UPS checks the bare ROM's size and CRC.
      base="$target"
      case "$target" in
        *.zip)
          base="$rom.base"
          unzip -p "$target" '*.gba' >"$base" || true
          ;;
      esac
      if ! ups apply --base "$base" --patch ${translation}/MOTHER3_EarthBound2_English_v${version}/mother3.ups --output "$rom.tmp" 2>/dev/null; then
        rm -f "$rom.tmp" "$rom.base"
        echo "Mother 3 English v${version} needs the Japanese ROM (CRC32 42ac9cb9); $target is not it" >&2
        exit 1
      fi
      rm -f "$rom.base"
      mv "$rom.tmp" "$rom"
    fi
  '';

  args = map (a: if a == "{target}" then "{state}/english/mother3.gba" else a) base.args;

  inherit (base) saves saveExcludes;
}
