# Between ares' cartridge save files and RetroArch's .srm: ares-srm.py.
{ pkgs }:
pkgs.runCommand "check-ares-srm"
  { nativeBuildInputs = [ (pkgs.python3.withPackages (p: [ p.pytest ])) ]; }
  ''
    GOTG_ARES_SRM=${../../src/client/env/emulators/ares-srm.py} \
      python -m pytest -q -p no:cacheprovider ${../../tests/client/test_ares_srm.py}
    touch $out
  ''
