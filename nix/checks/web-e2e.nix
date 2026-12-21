# The website in a real browser: headless Chromium against tests/web/mock_server.py,
# which tests/contract holds to the service's answers. Its screenshots are the output.
{ pkgs }:
let
  python = pkgs.python3.withPackages (ps: [
    ps.playwright
    ps.pytest
    ps.hypothesis
  ]);
in
pkgs.runCommand "check-web-e2e"
  {
    nativeBuildInputs = [ python ];
    PLAYWRIGHT_BROWSERS_PATH = pkgs.playwright-driver.browsers;
    PLAYWRIGHT_SKIP_VALIDATE_HOST_REQUIREMENTS = "true";
    FONTCONFIG_FILE = pkgs.makeFontsConf { fontDirectories = [ pkgs.dejavu_fonts ]; };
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
    python -m pytest tests/web/test_dom.py -q -p no:cacheprovider
  ''
