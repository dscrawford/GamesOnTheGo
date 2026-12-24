# ACGC-PC-Multiplayer, its Windows release (run under wine64): the Linux
# build is broken upstream. Reads disc, saves and settings from its cwd.
{
  stdenvNoCC,
  fetchurl,
  unzip,
}:
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "acgc-mp";
  version = "0.4.1";

  src = fetchurl {
    url =
      "https://github.com/vsimochi/ACGC-PC-Multiplayer/releases/download/"
      + "v${finalAttrs.version}/ACGC-PC-Multiplayer-${finalAttrs.version}-win64.zip";
    hash = "sha256-7axvQNucH6yjgptXzhnrbpaCCtrNMpqI+83AXNdAhhY=";
  };

  nativeBuildInputs = [ unzip ];
  sourceRoot = ".";

  installPhase = ''
    runHook preInstall
    mkdir -p $out/share/acgc-mp
    cp -r AnimalCrossing.exe SDL2.dll shaders version.txt $out/share/acgc-mp/
    runHook postInstall
  '';

  meta = {
    description = "Animal Crossing (GameCube) PC port with online multiplayer, Windows build";
    homepage = "https://github.com/vsimochi/ACGC-PC-Multiplayer";
    platforms = [ "x86_64-linux" ];
  };
})
