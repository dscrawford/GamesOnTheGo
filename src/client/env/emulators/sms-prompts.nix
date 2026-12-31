# sms-pc-port's prompt atlases (gx_prompts.cpp): <style>.png, 64x64 cells for A B X
# Y Z L R C. Only SMS Launcher draws them; labels follow the port's default bindings.
{ pkgs }:
let
  inherit (pkgs) lib;
  circle = fill: label: ''
    <circle cx="32" cy="32" r="27" fill="${fill}" stroke="#111" stroke-width="3"/>
    <text x="32" y="33" font-size="34" fill="#fff">${label}</text>
  '';
  # A shoulder, a trigger or a key: a rounded box with its name.
  box = label: size: ''
    <rect x="3" y="12" width="58" height="40" rx="10" fill="#2b2b2b" stroke="#ddd" stroke-width="3"/>
    <text x="32" y="33" font-size="${toString size}" fill="#fff">${label}</text>
  '';
  stick = label: ''
    <circle cx="32" cy="32" r="27" fill="#2b2b2b" stroke="#ddd" stroke-width="3"/>
    <circle cx="32" cy="32" r="16" fill="#555" stroke="#ddd" stroke-width="2"/>
    <text x="32" y="33" font-size="20" fill="#fff">${label}</text>
  '';
  atlas =
    name: cells:
    pkgs.writeText "${name}.svg" ''
      <svg xmlns="http://www.w3.org/2000/svg" width="512" height="64" viewBox="0 0 512 64"
           font-family="DejaVu Sans" font-weight="bold" text-anchor="middle" dominant-baseline="central">
      ${lib.concatImapStrings (
        i: c: ''<g transform="translate(${toString ((i - 1) * 64)} 0)">${c}</g>''
      ) cells}
      </svg>
    '';
  styles = {
    # SDL's names for the 360 clone's buttons, as pad.cpp's defaults bind them:
    # Z on RB, L and R on the triggers, the C-stick on the right stick.
    xbox = atlas "xbox" [
      (circle "#3a9b3a" "A")
      (circle "#c8322d" "B")
      (circle "#2a6fc9" "X")
      (circle "#d8a300" "Y")
      (box "RB" 26)
      (box "LT" 26)
      (box "RT" 26)
      (stick "R")
    ];
    keyboard = atlas "keyboard" [
      (box "LMB" 22)
      (box "RMB" 22)
      (box "Q" 28)
      (box "E" 28)
      (box "Tab" 22)
      (box "Shift" 17)
      (box "Space" 15)
      (box "IJKL" 18)
    ];
  };
in
pkgs.runCommand "sms-prompts"
  {
    nativeBuildInputs = [ pkgs.librsvg ];
    FONTCONFIG_FILE = pkgs.makeFontsConf { fontDirectories = [ pkgs.dejavu_fonts ]; };
  }
  ''
    mkdir -p $out
    ${lib.concatStrings (
      lib.mapAttrsToList (n: svg: ''
        rsvg-convert -w 512 -h 64 ${svg} -o $out/${n}.png
      '') styles
    )}
  ''
