# Between ares' N64 save files and RetroArch's .srm: n64-srm.py.
{ pkgs }:
pkgs.runCommand "check-n64-srm"
  { nativeBuildInputs = [ (pkgs.python3.withPackages (p: [ p.pytest ])) ]; }
  ''
    GOTG_N64_SRM=${../../src/client/env/emulators/n64-srm.py} \
      python -m pytest -q -p no:cacheprovider ${../../tests/client/test_n64_srm.py}
    touch $out
  ''
