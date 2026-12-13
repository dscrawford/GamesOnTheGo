# vodka's Linux release: a D3D12 Xbox Series compatibility layer, forked from
# larp, run under Proton (umu-run). Unofficial Linux build by Herolias.
{
  lib,
  stdenvNoCC,
  fetchurl,
  makeWrapper,
  bash,
  coreutils,
  gnused,
  gnugrep,
  umu-launcher,
}:
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "vodka";
  version = "0.5.5-linux.2";

  src = fetchurl {
    url =
      "https://github.com/Herolias/vodka-linux/releases/download/"
      + "v${finalAttrs.version}/vodka-linux-x64.tar.gz";
    hash = "sha256-sFHzBn9YCGRgKkVqCYH/wwSRxWiAgySIOeC9H+cc87M=";
  };

  nativeBuildInputs = [ makeWrapper ];
  buildInputs = [ bash ];

  sourceRoot = "vodka-linux-x64";
  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall

    mkdir -p $out/share/vodka $out/bin
    cp -r vodka.exe shader-replace linux docs licenses $out/share/vodka/
    chmod +x $out/share/vodka/linux/*.sh

    makeWrapper $out/share/vodka/linux/run.sh $out/bin/vodka \
      --prefix PATH : ${
        lib.makeBinPath [
          umu-launcher
          coreutils
          gnused
          gnugrep
        ]
      } \
      --set LARP_NO_NIX_AUTO 1 \
      --set-default LARP_LINUX_CONFIG /dev/null

    runHook postInstall
  '';

  meta = {
    description = "Xbox Series D3D12 compatibility layer (vodka fork), run under Proton";
    homepage = "https://github.com/Herolias/vodka-linux";
    license = with lib.licenses; [
      gpl3Plus
      unfree
    ];
    platforms = [ "x86_64-linux" ];
    mainProgram = "vodka";
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
})
