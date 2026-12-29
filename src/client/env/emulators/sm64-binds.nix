# sm64-binds.sh with the tools it runs, wherever a launch puts it.
{ pkgs }:
pkgs.writeShellApplication {
  name = "gotg-sm64-binds";
  runtimeInputs = [
    pkgs.coreutils
    pkgs.gnugrep
    pkgs.gnused
  ];
  text = builtins.readFile ./sm64-binds.sh;
}
