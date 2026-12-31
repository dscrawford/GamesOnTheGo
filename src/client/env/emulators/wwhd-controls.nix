# wwhd-controls.sh with the tools it runs, wherever a launch puts it.
{ pkgs }:
pkgs.writeShellApplication {
  name = "gotg-wwhd-controls";
  runtimeInputs = [
    pkgs.coreutils
    pkgs.jq
  ];
  text = builtins.readFile ./wwhd-controls.sh;
}
