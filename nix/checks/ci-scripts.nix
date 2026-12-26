# The CI scripts with tests of their own (tests/ci), and shellcheck over them.
{ pkgs }:
let
  src = pkgs.lib.fileset.toSource {
    root = ../../.;
    fileset = pkgs.lib.fileset.unions [
      ../../.github/scripts/gone-sources.sh
      ../../.github/gone-sources.txt
      ../../tests/ci
    ];
  };
  tools = with pkgs; [
    bats
    jq
    coreutils
    gnused
    gnugrep
  ];
  # bats as this check runs it, outside the sandbox: CI's stress gate.
  runner = pkgs.writeShellApplication {
    name = "gotg-bats";
    runtimeInputs = tools;
    text = ''exec bats "$@"'';
  };
in
pkgs.runCommand "check-ci-scripts"
  {
    nativeBuildInputs = tools ++ [ pkgs.shellcheck ];
    passthru = { inherit runner; };
  }
  ''
    cp -r ${src} src && chmod -R u+w src && cd src
    patchShebangs .github/scripts tests/ci
    shellcheck .github/scripts/gone-sources.sh tests/ci/stub-nix
    bats --print-output-on-failure tests/ci
    touch $out
  ''
