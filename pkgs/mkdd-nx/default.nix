# MKDD-NX, the static recompilation of Mario Kart: Double Dash!! (USA, GM4E01).
# Upstream's AppImage patched onto nixpkgs like pkgs/nookery: the recompiled
# game is generated from the disc and not in the source, so it cannot be built.
{
  lib,
  stdenv,
  fetchurl,
  appimageTools,
  autoPatchelfHook,
  makeWrapper,
  SDL2,
  libusb1,
}:
let
  pname = "mkdd-nx";
  version = "2.1.4";
  src = fetchurl {
    url = "https://github.com/digdat0/mkdd-nx/releases/download/v${version}/MKDD-NX-x86_64.AppImage";
    hash = "sha256-woA329gqxv5lukIkEUgZU6xRVooapwP3FblMc5BjKdQ=";
  };
  extracted = appimageTools.extract { inherit pname version src; };
in
stdenv.mkDerivation {
  inherit pname version;
  src = extracted;

  nativeBuildInputs = [
    autoPatchelfHook
    makeWrapper
  ];
  buildInputs = [ SDL2 ];

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall
    mkdir -p $out/share/mkdd-nx $out/bin
    install -m755 usr/bin/mkdd-nx $out/share/mkdd-nx/mkdd-nx
    # libusb is dlopened for Nintendo's GameCube controller adapter.
    makeWrapper $out/share/mkdd-nx/mkdd-nx $out/bin/mkdd-nx \
      --suffix LD_LIBRARY_PATH : ${lib.makeLibraryPath [ libusb1 ]}
    runHook postInstall
  '';

  meta = {
    description = "Static recompilation of Mario Kart: Double Dash!! (GameCube) for PC";
    homepage = "https://github.com/digdat0/mkdd-nx";
    # MIT for the port; the recompiled game code in the binary cannot be licensed.
    license = lib.licenses.unfree;
    platforms = [ "x86_64-linux" ];
    mainProgram = "mkdd-nx";
  };
}
