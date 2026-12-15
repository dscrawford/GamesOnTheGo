# larp's Linux release: a Windows program and the scripts that start it under
# Proton (umu-run). Nothing is built, so the hash is upstream's published one.
#
# Unfree in part: the zip carries DLSS, FidelityFX and Microsoft runtime DLLs.
{
  lib,
  stdenvNoCC,
  fetchurl,
  unzip,
  makeWrapper,
  bash,
  coreutils,
  gnused,
  gnugrep,
  umu-launcher,
}:
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "larp";
  version = "1.3.1";

  # GitHub removed larpcity/larp in Take-Two's takedown; upstream now self-hosts.
  src = fetchurl {
    url =
      "https://git.larpcity.xyz/larpcity/larp/releases/download/"
      + "v${finalAttrs.version}/larp-v${finalAttrs.version}-linux-linux-FULL.zip";
    hash = "sha256-8pDLhB6pKHOD47pVl5X/PURHeuJ/DKmdZPfJ5zi+mZ4=";
  };

  nativeBuildInputs = [
    unzip
    makeWrapper
  ];
  buildInputs = [ bash ];

  sourceRoot = "Larp";
  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall

    mkdir -p $out/share/larp $out/bin
    cp -r bin linux docs options.ini $out/share/larp/
    chmod +x $out/share/larp/linux/*.sh

    # LARP_NO_NIX_AUTO: its scripts enter `nix develop` when a tool is missing.
    # LARP_LINUX_CONFIG: a linux.env in the player's home must not reach a
    # launch whose every path gotg chose.
    makeWrapper $out/share/larp/linux/run.sh $out/bin/larp \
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
    description = "Xbox Series to D3D12 compatibility layer, run under Proton";
    homepage = "https://git.larpcity.xyz/larpcity/larp";
    license = with lib.licenses; [
      gpl3Plus
      unfree
    ];
    platforms = [ "x86_64-linux" ];
    mainProgram = "larp";
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
})
