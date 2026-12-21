# The picker's Steam artwork is the size Steam draws each piece at: a capsule
# the wrong shape is letterboxed in the library, and nothing else says so.
{ pkgs, packages }:
let
  art = packages.gotg-picker-art;
in
pkgs.runCommand "check-picker-art" { nativeBuildInputs = [ pkgs.imagemagick ]; } ''
  fail() { echo "FAIL: $*" >&2; exit 1; }
  size() { magick identify -format '%wx%h\n' "$1" | head -1; }
  corner() { magick "$1" -format '%[fx:p{0,0}.a]' info:; }

  ${pkgs.lib.concatStrings (
    pkgs.lib.mapAttrsToList (name: want: ''
      file=${art}/${if name == "icon" then "icon.png" else "${name}.png"}
      [ "$(size "$file")" = "${want}" ] || fail "${name} is $(size "$file"), not ${want}"
    '') art.sizes
  )}

  # Steam lays the logo over the hero, so its background has to be see-through;
  # the rest fill their frame.
  [ "$(corner ${art}/logo.png)" = 0 ] || fail "logo.png is not transparent"
  # A maskable icon and iOS's are cropped by the platform: no see-through corner.
  for name in capsule wide hero web/maskable-512 web/apple-touch-icon; do
    [ "$(corner ${art}/$name.png)" = 1 ] || fail "$name.png is not opaque"
  done

  sizes="$(magick identify -format '%w ' ${art}/icon.ico)"
  for want in 256 32 16; do
    case " $sizes" in *" $want "*) ;; *) fail "icon.ico has no $want px image: $sizes" ;; esac
  done
  touch $out
''
