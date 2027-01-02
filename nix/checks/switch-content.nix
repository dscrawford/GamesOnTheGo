# The Switch content reader and the recomps' extractor, against NCAs built
# under made-up keys: the layout and crypto are pinned, not any real dump.
{ pkgs }:
let
  python = pkgs.python3.withPackages (p: [
    p.cryptography
    p.pytest
  ]);
in
pkgs.runCommand "check-switch-content" { nativeBuildInputs = [ python ]; } ''
  export HOME=$TMPDIR
  cp ${../../src/client/env/switch/content.py} content.py
  cp ${../../src/client/env/switch/extract.py} extract.py
  cp ${../../tests/client/test_switch_content.py} test_switch_content.py
  cp ${../../tests/client/test_switch_extract.py} test_switch_extract.py
  python -m pytest -q -p no:cacheprovider test_switch_content.py test_switch_extract.py
  touch $out
''
