# The website in headless Chromium: against tests/web/mock_server.py, then offline
# play and server-made variants against the real service and EmulatorJS
# (e2e_offline.py, e2e_built_variant.py). Screenshots are the output.
{ pkgs, packages }:
let
  python = pkgs.python3.withPackages (ps: [
    ps.playwright
    ps.pytest
    ps.hypothesis
    ps.pillow
  ]);
in
pkgs.runCommand "check-web-e2e"
  {
    nativeBuildInputs = [ python ];
    PLAYWRIGHT_BROWSERS_PATH = pkgs.playwright-driver.browsers;
    PLAYWRIGHT_SKIP_VALIDATE_HOST_REQUIREMENTS = "true";
    FONTCONFIG_FILE = pkgs.makeFontsConf { fontDirectories = [ pkgs.dejavu_fonts ]; };
    GOTG_E2E_EJS = packages.emulatorjs;
    GOTG_E2E_WEB = packages.gotg-web;
  }
  ''
    mkdir -p repo/src repo/tests && cd repo
    cp -r ${../../src/gotg} src/gotg
    cp -r ${../../tests/web} tests/web
    cp -r ${../../tests/service} tests/service
    cp ${../../tests/conftest.py} tests/conftest.py
    cp ${../../pyproject.toml} pyproject.toml
    chmod -R u+w src tests
    export HOME=$TMPDIR
    PYTHONPATH=src:tests/web python tests/web/e2e_render.py $out/screenshots
    PYTHONPATH=src:tests/service:tests/web python tests/web/e2e_offline.py $out/offline
    PYTHONPATH=src:tests/service:tests/web python tests/web/e2e_built_variant.py $out/built
    python -m pytest tests/web/test_dom.py -q -p no:cacheprovider
  ''
