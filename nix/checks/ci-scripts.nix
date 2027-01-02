# CI's own decisions (tests/ci): on the files real PRs changed, gone-sources and attic-push.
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
      ../../.github/gone-sources.txt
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
      shellcheck
    ];
  }
  ''
    export HOME=$TMPDIR
    cp -r ${tree} $TMPDIR/tree
    chmod -R u+w $TMPDIR/tree
    patchShebangs --build $TMPDIR/tree/.github/scripts >/dev/null
    export GOTG_CI_TREE=$TMPDIR/tree
    # gone-sources.bats finds its script and stand-in nix beside it, shebangs patched.
    cp -r ${../../tests/ci} $TMPDIR/tree/tests/ci
    chmod -R u+w $TMPDIR/tree/tests/ci
    patchShebangs --build $TMPDIR/tree/tests/ci >/dev/null
    shellcheck $TMPDIR/tree/.github/scripts/{gone-sources,attic-push}.sh $TMPDIR/tree/tests/ci/stub-nix
    bats --print-output-on-failure $TMPDIR/tree/tests/ci
    touch $out
  ''
