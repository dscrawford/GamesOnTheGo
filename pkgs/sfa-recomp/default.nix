# Star Fox: Assault static recompilation (Elroy1995/starfox-assault-recomp):
# the GameCube code translated to C, GX on OpenGL, AX on SDL2. The source build
# needs the disc (it splits main.dol), so this is upstream's Linux tarball
# patched onto nixpkgs. Only the USA program; sfa-eu and the room server stay out.
{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  SDL2,
}:
stdenv.mkDerivation (finalAttrs: {
  pname = "sfa-recomp";
  version = "0.2.33";

  src = fetchurl {
    url =
      "https://github.com/Elroy1995/starfox-assault-recomp/releases/download/"
      + "v${finalAttrs.version}/sfa-recomp-linux-x86_64.tar.gz";
    hash = "sha256-ogm8SquvHxG5ZaU8VmIZ0Oth7FHuwj+9aY8r4E9o6Z0=";
  };

  nativeBuildInputs = [ autoPatchelfHook ];
  buildInputs = [ SDL2 ];

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall
    install -Dm755 sfa $out/bin/sfa
    install -Dm644 -t $out/share/doc/sfa-recomp PLAY.txt font-licenses.txt
    runHook postInstall
  '';

  meta = {
    description = "Native PC port of Star Fox: Assault (GameCube), a static recompilation";
    homepage = "https://github.com/Elroy1995/starfox-assault-recomp";
    # The repo says CC0, but it is recompiled game code: unfree is the honest label.
    license = lib.licenses.unfree;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = [ "x86_64-linux" ];
    mainProgram = "sfa";
  };
})
