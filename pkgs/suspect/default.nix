# Suspect Classic, a larp-derived Xbox Series engine for NVIDIA cards, run under
# Proton. The release ZIP: its source build needs MSVC, dxc and a PGO pass.
{
  lib,
  stdenvNoCC,
  fetchurl,
  unzip,
  makeWrapper,
  coreutils,
  findutils,
  umu-launcher,
}:
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "suspect";
  version = "3.1.0";
  # The release whose SHA256SUMS.txt the hash below is from; Classic stayed at
  # 3.1.0 through it.
  passthru.release = "3.2.0";

  src = fetchurl {
    url =
      "https://github.com/DKSus17/Suspect/releases/download/v${finalAttrs.passthru.release}/"
      + "Suspect-Classic-${finalAttrs.version}.zip";
    # SHA256SUMS.txt: d73799c38733a78cdb1904029cbab50679db32313f56635da717a8e3b1265e13
    hash = "sha256-1zeZw4czp4zbGQQCnLq1BnnbMjE/VmNdpxeo47EmXhM=";
  };
  sourceRoot = ".";

  nativeBuildInputs = [
    makeWrapper
    unzip
  ];

  dontConfigure = true;
  dontBuild = true;

  # `suspect <dump> [flags]`: the engine takes only Wine paths, so the title and
  # the SUSPECT_* folders become Z:\ ones, as upstream's launcher makes them.
  installPhase = ''
    runHook preInstall

    mkdir -p $out/share/suspect $out/bin
    cp -r . $out/share/suspect/
    rm -f $out/share/suspect/env-vars

    makeWrapper ${lib.getExe' umu-launcher "umu-run"} $out/bin/suspect \
      --prefix PATH : ${
        lib.makeBinPath [
          coreutils
          findutils
        ]
      } \
      --run 'wine_path() { local p; p=$(realpath -m -- "$1"); printf "Z:%s" "''${p//\//\\}"; }' \
      --run 'title=$(find -L "$1" -maxdepth 2 -iname game_scarlett_master.exe -print -quit); shift' \
      --run '[ -n "$title" ] || { echo "suspect: no game_scarlett_master.exe in the dump" >&2; exit 13; }' \
      --run 'export PRESSURE_VESSEL_FILESYSTEMS_RW="''${PRESSURE_VESSEL_FILESYSTEMS_RW:+$PRESSURE_VESSEL_FILESYSTEMS_RW:}$(dirname "$(realpath "$title")")"' \
      --run 'for v in SUSPECT_DATA_DIR SUSPECT_CACHE_DIR SUSPECT_MODS_DIR SUSPECT_SCREENSHOTS SUSPECT_BUG_REPORTS; do d=''${!v-}; case $d in /*) mkdir -p "$d"; export "$v=$(wine_path "$d")";; esac; done' \
      --run 'for v in SUSPECT_CONFIG SUSPECT_PROGRESS_FILE; do f=''${!v-}; case $f in /*) mkdir -p "$(dirname "$f")"; export "$v=$(wine_path "$f")";; esac; done' \
      --run 'set -- run "$(wine_path "$title")" --execute "$@"' \
      --add-flags $out/share/suspect/suspect-classic.exe

    runHook postInstall
  '';

  meta = {
    description = "Xbox Series compatibility layer for NVIDIA cards (Suspect Classic), run under Proton";
    homepage = "https://github.com/DKSus17/Suspect";
    license = with lib.licenses; [
      gpl3Plus
      # DLSS, Streamline, FidelityFX, XeSS and the Agility SDK ride in the ZIP.
      unfree
    ];
    platforms = [ "x86_64-linux" ];
    mainProgram = "suspect";
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
})
