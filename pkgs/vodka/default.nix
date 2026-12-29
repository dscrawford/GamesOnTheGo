# vodka: upstream Xbox Series D3D12 compatibility layer, run under Proton
# (umu-run), from its portable ZIP with its own linux/ wrapper scripts. The
# GitHub releases are gone (HTTP 451); the ZIP comes from the gotg Attic cache.
{
  lib,
  stdenvNoCC,
  requireFile,
  unzip,
  makeWrapper,
  bash,
  coreutils,
  gnused,
  gnugrep,
  umu-launcher,
}:
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "vodka";
  version = "0.9.2";

  src = requireFile {
    name = "vodka-win64_${finalAttrs.version}.zip";
    hash = "sha256-hmFzTXKX7PMvKVyIL4Hxk9DtWyCKoqhAYIEz1GqS+zw=";
    message = ''
      vodka ${finalAttrs.version}'s ZIP is substituted from https://nix-cache.dcraw.net/gotg.
      Without that cache, add the release's vodka-win64.zip, renamed to that:
        nix-store --add-fixed sha256 vodka-win64_${finalAttrs.version}.zip
    '';
  };
  sourceRoot = ".";

  nativeBuildInputs = [
    makeWrapper
    unzip
  ];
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
