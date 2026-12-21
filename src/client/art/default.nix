# GOTG's own Steam artwork, for the picker's shortcut: drawn from the logo and
# the picker's theme at build time, so a change to either is a change here.
{
  lib,
  runCommand,
  python3,
  resvg,
  imagemagick,
  yq-go,
  freefont_ttf,
  logo ? ../../ui/assets/logo.svg,
  theme ? ../../../config/theme.yaml,
}:

runCommand "gotg-picker-art"
  {
    nativeBuildInputs = [
      python3
      resvg
      imagemagick
      yq-go
    ];
    passthru.sizes = {
      capsule = "600x900";
      wide = "920x430";
      hero = "3840x1240";
      logo = "1280x400";
      icon = "256x256";
      "web/icon-192" = "192x192";
      "web/icon-512" = "512x512";
      "web/maskable-512" = "512x512";
      "web/apple-touch-icon" = "180x180";
    };
    meta.license = lib.licenses.cc0;
  }
  ''
    mkdir -p $out svg
    yq -o=json ${theme} >theme.json
    python3 ${./render.py} ${logo} theme.json svg
    for name in capsule wide hero logo icon; do
      resvg --skip-system-fonts --use-fonts-dir ${freefont_ttf}/share/fonts/truetype \
        svg/$name.svg $name.png
    done
    for name in capsule wide hero logo; do
      cp $name.png $out/
    done
    # Every size a list icon is drawn at, each resampled from the full one.
    magick icon.png -define icon:auto-resize=256,128,64,48,32,16 $out/icon.ico
    cp icon.png $out/icon.png
    # The website's installed-app icons (nix/gotg-web.nix puts them under /ui/icons/).
    mkdir -p $out/web
    font="--skip-system-fonts --use-fonts-dir ${freefont_ttf}/share/fonts/truetype"
    resvg $font -w 192 -h 192 svg/web.svg $out/web/icon-192.png
    resvg $font -w 512 -h 512 svg/web.svg $out/web/icon-512.png
    resvg $font svg/maskable.svg $out/web/maskable-512.png
    resvg $font svg/apple-touch.svg $out/web/apple-touch-icon.png
  ''
