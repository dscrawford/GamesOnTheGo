# dkr-r-controls.sh with the tools it runs, wherever a launch puts it.
{ pkgs }:
pkgs.writeShellApplication {
  name = "gotg-dkr-r-controls";
  runtimeInputs = [
    pkgs.coreutils
    pkgs.gnugrep
    pkgs.gnused
  ];
  text = builtins.readFile ./dkr-r-controls.sh;
}
