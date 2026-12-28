# CI's own decisions, on the files real PRs changed: tests/ci.
{ pkgs }:
let
  # What e2e-paths.sh reads to trace the suite, so the tests trace the real tree.
  tree = pkgs.lib.fileset.toSource {
    root = ../../.;
    fileset = pkgs.lib.fileset.unions [
      ../../.github/scripts
      ../../.github/workflows/e2e.yml
      ../../tests/e2e
      ../../k8s/controllers
      ../../src/ui
      ../../src/client/lib
      ../../src/client/bin
      ../../src/client/env
      ../../config
      ../../flake.nix
      ../../flake.lock
      ../../nix/packages.nix
      ../../rust
    ];
  };
in
pkgs.runCommand "check-ci-scripts"
  {
    nativeBuildInputs = with pkgs; [
      bats
      gitMinimal
      jq
      coreutils
      gnugrep
      gnused
      gawk
      findutils
    ];
  }
  ''
    export HOME=$TMPDIR
    cp -r ${tree} $TMPDIR/tree
    chmod -R u+w $TMPDIR/tree
    patchShebangs --build $TMPDIR/tree/.github/scripts >/dev/null
    export GOTG_CI_TREE=$TMPDIR/tree
    bats --print-output-on-failure ${../../tests/ci}
    touch $out
  ''
