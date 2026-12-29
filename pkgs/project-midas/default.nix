# Project Midas, murkantor's PC port of GoldenEye 007 off the N64 decomp. The
# release's Linux build, patched onto nixpkgs' SDL3 in place of the one it
# bundles.
#
# It finds midas.ini, the controller databases and Data/ beside itself, unless
# GE_ROOT names another root; the launcher points that at {state}.
{
  lib,
  stdenv,
  fetchurl,
  unzip,
  autoPatchelfHook,
  sdl3,
}:
stdenv.mkDerivation rec {
  pname = "project-midas";
  version = "1.1.0";
  src = fetchurl {
    url =
      "https://github.com/murkantor/Project-Midas/releases/download/"
      + "v${version}/ProjectMidas-v${version}-linux.zip";
    hash = "sha256-M00Yqnie9+1Xjphnam6ULgbPZmSs3t0rgmIb9rd/+H8=";
  };

  nativeBuildInputs = [
    unzip
    autoPatchelfHook
  ];
  buildInputs = [
    sdl3
    stdenv.cc.cc.lib
  ];

  sourceRoot = "ProjectMidas-v${version}-linux";
  dontConfigure = true;
  dontBuild = true;
  # Unstripped upstream; its crash reports read ProjectMidas.syms, not the ELF.
  dontStrip = true;

  installPhase = ''
    runHook preInstall
    share=$out/share/project-midas
    mkdir -p $share $out/bin
    rm libSDL3.so.0
    cp -r . $share/
    chmod +x $share/ProjectMidas
    ln -s $share/ProjectMidas $out/bin/project-midas
    runHook postInstall
  '';

  meta = {
    description = "Project Midas, a native PC port of GoldenEye 007 off the N64 decompilation";
    homepage = "https://github.com/murkantor/Project-Midas";
    # MIT covers only the port layer; the decompiled game code has no licence.
    license = lib.licenses.unfree;
    platforms = [ "x86_64-linux" ];
    mainProgram = "project-midas";
  };
}
