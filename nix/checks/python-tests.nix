# The Python suites. buildPythonApplication used to run these through
# pytestCheckHook; a uv2nix venv has no such hook, so they get a check of
# their own rather than quietly stopping.
{ pkgs, py }:
let
  # deps.all rather than deps.default: the dev group is where pytest is.
  venv = py.set.mkVirtualEnv "gotg-test-env" py.workspace.deps.all;
  # Only the platform files, whose headers name each emulator (test_details).
  envRoot = ../../src/client/env;
  platformEnvs = builtins.filterSource (
    path: type: type == "regular" && pkgs.lib.hasSuffix ".nix" path && dirOf path == toString envRoot
  ) envRoot;
in
# node runs the browser player's stick.js (test_play); curl, shellcheck and pwsh
# run the download scripts the service writes (test_download_script).
pkgs.runCommand "check-python-tests" {
  nativeBuildInputs = [
    venv
    pkgs.nodejs
    pkgs.curl
    pkgs.shellcheck
    pkgs.powershell
  ];
} ''
  mkdir repo && cd repo
  cp -r ${../../tests} tests
  # The contract drift-guards read the shell client's patterns and the
  # project version; nothing else of src/client, so a client edit does
  # not re-run this suite.
  mkdir -p src/client/lib
  cp -r ${../../src/gotg} src/gotg
  # The picker's model half — catalog, paging, cursor — holds no
  # pygame on purpose, so it runs in this venv like anything else.
  # Its drawing does not, and is not tested here.
  cp -r ${../../src/ui} src/ui
  # tests/web drives the stream bridge against the service.
  mkdir -p src/bridge && cp ${../../src/bridge/gotg_stream_bridge.py} src/bridge/gotg_stream_bridge.py
  # The theme and settings the picker reads.
  cp -r ${../../config} config
  # The one install line, which test_install_link holds the docs to.
  mkdir -p docs && cp ${../../docs/install.md} docs/install.md
  cp ${../../src/client/lib/common.sh} src/client/lib/common.sh
  # The browser player's cores are packaged from the list the service
  # reads (test_play), and /ports names a game's builds by the
  # environment files (test_ports), and the variants Nix builds whole
  # are laid out by their files (test_play).
  mkdir -p nix src/client/env
  cp ${../../nix/emulatorjs.nix} nix/emulatorjs.nix
  cp -r ${../../src/client/env/games} src/client/env/games
  cp -r ${../../src/client/env/roms} src/client/env/roms
  cp ${platformEnvs}/*.nix src/client/env/
  # test_gpu holds the picker to the client's card rule.
  cp ${../../src/client/env/gpu.sh} src/client/env/gpu.sh
  cp ${../../pyproject.toml} pyproject.toml
  chmod -R u+w tests src config nix
  # Random order; the seed comes from $out, so the same inputs replay it.
  seed=$(printf %s "$out" | cksum | cut -d" " -f1)
  echo "pytest-randomly seed: $seed"
  # And how the controller suite is split across the cluster's nodes: pure,
  # beside a suite that otherwise needs real devices.
  # A worker per core: 168 s on one was python-tests' whole run.
  python -m pytest tests/service tests/indexer tests/ui tests/web tests/contract tests/e2e/test_shards.py -q \
    -p no:cacheprovider -p randomly --randomly-seed="$seed" -n "$NIX_BUILD_CORES"
  touch $out
''
