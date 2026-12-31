# The Wind Waker HD's package ships the shader template setup prepares shaders
# from: the one the port's source pins, where setup looks for it.
{ pkgs }:
let
  wwhd = pkgs.callPackage ../../pkgs/wwhd { sdl3 = (pkgs.callPackage ../../pkgs/sdl3.nix { }).game; };
  inherit (wwhd) shaderTemplate src;
  # The real package is too long a build for CI; its install step is read instead.
  installed = pkgs.lib.hasInfix (builtins.unsafeDiscardStringContext "cp ${shaderTemplate} $out/share/wwhd/tools/shadercache/template.bin") (
    builtins.unsafeDiscardStringContext wwhd.buildCommand
  );
in
assert pkgs.lib.assertMsg installed
  "pkgs/wwhd no longer installs the shader template at tools/shadercache/template.bin";
pkgs.runCommand "check-wwhd-shaders" { nativeBuildInputs = [ pkgs.jq ]; } ''
  set -u
  want="$(jq -r .sha256 ${src}/tools/shadercache/template.ref)"
  got="$(sha256sum ${shaderTemplate} | cut -d' ' -f1)"
  [ "$want" = "$got" ] || { echo "FAIL: template $got, the port pins $want" >&2; exit 1; }
  grep -q 'Path(PKG) / "tools/shadercache/template.bin"' ${src}/tools/installer/setup.py ||
    { echo "FAIL: setup no longer looks for tools/shadercache/template.bin" >&2; exit 1; }
  touch $out
''
