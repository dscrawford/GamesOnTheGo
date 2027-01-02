# The bar over the game's window on sway rather than across the output,
# handed from a launcher to the game and following it (overlay-placement.sh).
{ pkgs, packages }:
pkgs.runCommand "check-overlay-placement"
  {
    nativeBuildInputs = [
      pkgs.sway-unwrapped
      pkgs.foot
      pkgs.grim
      pkgs.imagemagick
      pkgs.python3
    ];
    FONTCONFIG_FILE = pkgs.makeFontsConf { fontDirectories = [ pkgs.dejavu_fonts ]; };
  }
  ''
    bash ${./overlay-placement.sh} ${packages.gotg-killswitch}/libexec/gotg-killswitch $out
  ''
