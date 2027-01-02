# Vodka Continued: the maintained fork of skuza's VODKA (a larp fork), its
# Windows CLI started under Proton by upstream's own linux/run.sh. Nothing is
# built; the hash is the one in the release's SHA256SUMS.txt.
{
  lib,
  stdenvNoCC,
  fetchurl,
  unzip,
  makeWrapper,
  bash,
  coreutils,
  gnugrep,
  umu-launcher,
}:
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "vodka-continued";
  version = "1.1.5";

  # Only git.gtahub.st and its CodeFloe mirror are upstream's; a GitHub
  # "vodka-continued-pc-build" org re-uploads unverifiable builds.
  src = fetchurl {
    url =
      "https://git.gtahub.st/ClemEsBot1/vodka-continued/releases/download/"
      + "vodka-continued-${finalAttrs.version}/vodka-continued-win64.zip";
    hash = "sha256-Qyav+usnlsIJ9kUYSQssAkhgvaXbtD3vZCHc2sflcL4=";
  };
  sourceRoot = ".";

  nativeBuildInputs = [
    unzip
    makeWrapper
  ];
  buildInputs = [ bash ];

  dontConfigure = true;
  dontBuild = true;

  # Not the Tauri launcher, nor native/ (Hustler): `run` is the Legacy
  # renderer, the one that plays the shared data folder.
  installPhase = ''
    runHook preInstall

    mkdir -p $out/share/vodka-continued $out/bin
    cp -r vodka-continued.exe shader-replace linux licenses LICENSE $out/share/vodka-continued/
    chmod +x $out/share/vodka-continued/linux/*.sh
    patchShebangs $out/share/vodka-continued/linux

    makeWrapper $out/share/vodka-continued/linux/run.sh $out/bin/vodka-continued \
      --prefix PATH : ${
        lib.makeBinPath [
          umu-launcher
          coreutils
          gnugrep
        ]
      }

    runHook postInstall
  '';

  meta = {
    description = "Xbox Series layer for Windows (a VODKA fork), run under Proton";
    homepage = "https://git.gtahub.st/ClemEsBot1/vodka-continued";
    license = lib.licenses.gpl3Plus;
    platforms = [ "x86_64-linux" ];
    mainProgram = "vodka-continued";
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
})
