# gotg-stream-bridge: the gate in front of moonlight-web-stream on a stream host.
# A program of its own, never a dependency of the service (src/gotg stays stdlib-only
# and this one only shares its posture).
{
  lib,
  stdenvNoCC,
  makeWrapper,
  python3,
  moonlight-web-stream,
}:
stdenvNoCC.mkDerivation {
  pname = "gotg-stream-bridge";
  version = "0.1.0";
  src = ./gotg_stream_bridge.py;
  dontUnpack = true;
  nativeBuildInputs = [ makeWrapper ];
  installPhase = ''
    install -Dm644 $src $out/libexec/gotg_stream_bridge.py
    makeWrapper ${python3.interpreter} $out/bin/gotg-stream-bridge \
      --add-flags "-I $out/libexec/gotg_stream_bridge.py" \
      --set-default GOTG_WEB_SERVER ${lib.getExe moonlight-web-stream}
  '';
  passthru = { inherit moonlight-web-stream; };
  meta = {
    description = "The browser client's bridge and gate on a GOTG stream host";
    mainProgram = "gotg-stream-bridge";
    license = lib.licenses.gpl3Plus;
  };
}
