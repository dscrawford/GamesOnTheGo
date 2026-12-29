# RampageRE: the native Rampage: Total Destruction port, a reimplementation that
# reads the game from the disc's RAMPAGE.VOL and ELF. Upstream's Linux tarball (its
# CI on Ubuntu 22.04) patched onto nixpkgs; it needs only SDL2 and GL.
{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  SDL2,
  libGL,
}:
stdenv.mkDerivation (finalAttrs: {
  pname = "rampagere";
  version = "1.2.10";

  src = fetchurl {
    url =
      "https://github.com/jjmhalew/RampageRE/releases/download/"
      + "v${finalAttrs.version}/RampageRE-linux-x86_64-v${finalAttrs.version}.tar.gz";
    hash = "sha256-NjfdPmgVxiMwlAYbPkafres3zPENWubLJy+Ozb56580=";
  };

  nativeBuildInputs = [ autoPatchelfHook ];
  buildInputs = [
    SDL2
    libGL
  ];

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall
    install -Dm755 rampage $out/bin/rampage
    install -Dm644 -t $out/share/doc/rampagere README.md docs/NATIVE.md docs/TEXTURES.md
    runHook postInstall
  '';

  meta = {
    description = "Native PC port of Rampage: Total Destruction (PS2)";
    homepage = "https://github.com/jjmhalew/RampageRE";
    license = lib.licenses.gpl3Only;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = [ "x86_64-linux" ];
    mainProgram = "rampage";
  };
})
