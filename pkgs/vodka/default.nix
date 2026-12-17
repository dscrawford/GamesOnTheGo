# vodka: upstream Xbox Series D3D12 compatibility layer, run under Proton
# (umu-run). Packaged directly from skuza-oss/vodka's portable ZIP, which
# ships its own linux/ wrapper scripts from 0.7.0 onward.
{
  lib,
  stdenvNoCC,
  fetchzip,
  makeWrapper,
  bash,
  coreutils,
  gnused,
  gnugrep,
  umu-launcher,
}:
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "vodka";
  version = "0.7.7";

  src = fetchzip {
    url =
      "https://github.com/skuza-oss/vodka/releases/download/"
      + "v${finalAttrs.version}/vodka-win64.zip";
    hash = "sha256-4mhdzBgCc8DapnB0h3RsJd8I5vDxMAgvO59AB1TZ0yY=";
    stripRoot = false;
  };

  nativeBuildInputs = [ makeWrapper ];
  buildInputs = [ bash ];

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall

    mkdir -p $out/share/vodka $out/bin
    cp -r vodka.exe shader-replace linux licenses $out/share/vodka/
    chmod +x $out/share/vodka/linux/*.sh

    makeWrapper $out/share/vodka/linux/run.sh $out/bin/vodka \
      --prefix PATH : ${
        lib.makeBinPath [
          umu-launcher
          coreutils
          gnused
          gnugrep
        ]
      }

    runHook postInstall
  '';

  meta = {
    description = "Xbox Series D3D12 compatibility layer, run under Proton";
    homepage = "https://github.com/skuza-oss/vodka";
    license = with lib.licenses; [
      gpl3Plus
      unfree
    ];
    platforms = [ "x86_64-linux" ];
    mainProgram = "vodka";
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
})
