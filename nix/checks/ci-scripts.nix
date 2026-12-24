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
in
pkgs.runCommand "check-ci-scripts"
  {
    nativeBuildInputs = with pkgs; [
      bats
      jq
      shellcheck
      coreutils
      gnused
      gnugrep
    ];
  }
  ''
    cp -r ${src} src && chmod -R u+w src && cd src
    patchShebangs .github/scripts tests/ci
    shellcheck .github/scripts/gone-sources.sh tests/ci/stub-nix
    bats --print-output-on-failure tests/ci
    touch $out
  ''
