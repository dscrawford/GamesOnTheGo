# Rocket-R, ThatGuyMcd's N64Recomp/RT64 port of Rocket: Robot on Wheels. The
# release AppImage, unpacked and patched onto nixpkgs like DKR-R: not run
# through FUSE, and none of the Ubuntu libraries it bundles are kept.
#
# The binary finds assets/ beside itself, so usr/bin is kept whole.
{
  lib,
  stdenv,
  fetchurl,
  appimageTools,
  autoPatchelfHook,
  makeWrapper,
  SDL2,
  gtk3,
  glib,
  vulkan-loader,
}:
let
  pname = "rocket-r";
  version = "1.0.1";
  src = fetchurl {
    # The tag is spelt `v.1.0.1`.
    url =
      "https://github.com/ThatGuyMcd/Rocket-R/releases/download/"
      + "v.${version}/Rocket-R-${version}-Linux-x86_64.AppImage";
    hash = "sha256-ggSMDXqKtVVepfZjzefOwVY/eZkT7TkLEtD2412WGO4=";
  };
  extracted = appimageTools.extract { inherit pname version src; };
in
stdenv.mkDerivation {
  inherit pname version;
  src = extracted;

  nativeBuildInputs = [
    autoPatchelfHook
    makeWrapper
  ];

  buildInputs = [
    SDL2
    gtk3
    glib
    stdenv.cc.cc.lib
  ];

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall
    share=$out/share/rocket-r
    mkdir -p $share
    cp -r usr/bin/. $share/bin/
    chmod -R u+w $share/bin
    chmod +x $share/bin/Rocket-R
    makeWrapper $share/bin/Rocket-R $out/bin/rocket-r \
      --suffix LD_LIBRARY_PATH : ${lib.makeLibraryPath [ vulkan-loader ]}
    runHook postInstall
  '';

  meta = {
    description = "Rocket-R, a native port of Rocket: Robot on Wheels on N64Recomp and RT64";
    homepage = "https://github.com/ThatGuyMcd/Rocket-R";
    # GPL-3.0 source, but the binary holds recompiled game code.
    license = lib.licenses.unfree;
    platforms = [ "x86_64-linux" ];
    mainProgram = "rocket-r";
  };
}
