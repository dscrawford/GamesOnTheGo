# Upstream adds the shader template only when packaging a release, so it is read out
# of the public zip by range requests; the hash is the port's own pin (template.ref).
{
  lib,
  runCommand,
  python3,
}:
let
  tag = "v0.6.2";
  zip = "WindWakerHD-${tag}-linux-x86_64";
in
runCommand "wwhd-shader-template.bin"
  {
    nativeBuildInputs = [ python3 ];
    impureEnvVars = lib.fetchers.proxyImpureEnvVars;
    outputHashMode = "flat";
    outputHashAlgo = "sha256";
    outputHash = "19414fb6c12034079d06c1c68f1c5127dd198fde0befd383a29729dbce9779fb";
    passthru = { inherit tag; };
  }
  ''
    python3 -I ${./remote-zip.py} \
      https://github.com/ZeldaWWHDRecomp/ZeldaWWHDRecomp/releases/download/${tag}/${zip}.zip \
      ${zip}/tools/shadercache/template.bin $out
  ''
