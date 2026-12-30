# Darner: an Xbox Series layer for Windows (a larp fork), its release exe
# under Proton. Not built from source: a release carries parts made by running the game.
{
  lib,
  stdenvNoCC,
  fetchurl,
  makeWrapper,
  bash,
  coreutils,
  diffutils,
  umu-launcher,
}:
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "darner";
  version = "2026.12.30.01";

  # Announced on git.gtahub.st; the Radicle mirror (rad:z3ULDktgDAGeQZNxJa1e6gfoNzFzt) lags it.
  src = fetchurl {
    url = "https://git.gtahub.st/TrustNo1/Darner/releases/download/v${finalAttrs.version}/darner.exe";
    hash = "sha256-EOK+iNJVYQZFug3iIAfC70Z9domChXTDmbkuG64tBxM=";
  };

  nativeBuildInputs = [ makeWrapper ];
  buildInputs = [ bash ];

  dontUnpack = true;
  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall

    install -Dm644 $src $out/share/darner/darner.exe
    install -Dm755 ${./darner.sh} $out/share/darner/darner.sh
    patchShebangs $out/share/darner/darner.sh
    makeWrapper $out/share/darner/darner.sh $out/bin/darner \
      --set DARNER_STORE_EXE $out/share/darner/darner.exe \
      --prefix PATH : ${
        lib.makeBinPath [
          umu-launcher
          coreutils
          diffutils
        ]
      }

    runHook postInstall
  '';

  meta = {
    description = "Xbox Series layer for Windows (a larp fork), run under Proton";
    homepage = "https://git.gtahub.st/TrustNo1/Darner";
    license = with lib.licenses; [
      gpl3Plus
      unfree
    ];
    platforms = [ "x86_64-linux" ];
    mainProgram = "darner";
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
})
