# sms-controls.sh with the tools it runs, wherever a launch puts it.
{ pkgs }:
pkgs.writeShellApplication {
  name = "gotg-sms-controls";
  runtimeInputs = [
    pkgs.coreutils
    pkgs.gawk
    pkgs.gnused
    pkgs.jq
  ];
  text = builtins.readFile ./sms-controls.sh;
}
