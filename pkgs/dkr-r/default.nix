# DKR-R, ThatGuyMcd's N64Recomp/RT64 port of Diddy Kong Racing. The release
# AppImage, unpacked and patched onto nixpkgs like Dusklight: not run through
# FUSE, and none of the Ubuntu libraries it bundles are kept.
#
# The binary finds assets/ beside itself and its helpers in ../libexec/dkr-r,
# so the AppImage's usr/ tree is kept as it is under share/dkr-r.
{
  lib,
  stdenv,
  fetchurl,
  appimageTools,
  autoPatchelfHook,
  makeWrapper,
  SDL2,
  sdl3,
  curl,
  gtk3,
  glib,
  libsecret,
  vulkan-loader,
  util-linux,
  iproute2,
  bash,
}:
let
  pname = "dkr-r";
  version = "1.0.25";
  src = fetchurl {
    url =
      "https://github.com/ThatGuyMcd/DKR-R/releases/download/"
      + "Version${version}/DKR-R-Version${version}-Linux-x86_64.AppImage";
    hash = "sha256-QpqGfCETwnn0TVbB2J55ty24f1zJzip2/lk55rsLxAg=";
  };
  extracted = appimageTools.extract { inherit pname version src; };
  dlopened = [
    vulkan-loader
    libsecret
  ];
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
    sdl3
    curl
    gtk3
    glib
    stdenv.cc.cc.lib
  ]
  ++ dlopened;

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall
    share=$out/share/dkr-r
    mkdir -p $share/bin $share/libexec/dkr-r
    cp -r usr/bin/. $share/bin/
    cp -r usr/libexec/dkr-r/. $share/libexec/dkr-r/
    # Its own SDL3 is replaced by nixpkgs'. lib/dkr-r/classic is a second,
    # older runtime (160 MiB) for online Compatibility Mode with v1.0.20-21
    # players only; it is left out.
    rm $share/libexec/dkr-r/libSDL3.so.0
    chmod -R u+w,+x $share/bin/DKR-R $share/libexec/dkr-r
    makeWrapper $share/bin/DKR-R $out/bin/dkr-r \
      --suffix LD_LIBRARY_PATH : ${lib.makeLibraryPath dlopened}
    substitute ${./offline.sh} $out/bin/dkr-r-offline \
      --replace-fail @dkr@ $out/bin/dkr-r \
      --replace-fail "#!/usr/bin/env bash" "#!${lib.getExe bash}"
    chmod +x $out/bin/dkr-r-offline
    wrapProgram $out/bin/dkr-r-offline \
      --prefix PATH : ${
        lib.makeBinPath [
          util-linux
          iproute2
        ]
      }
    runHook postInstall
  '';

  meta = {
    description = "DKR-R, a native port of Diddy Kong Racing on N64Recomp and RT64";
    homepage = "https://github.com/ThatGuyMcd/DKR-R";
    # MIT and GPL-3.0 source, but the binary holds recompiled game code.
    license = lib.licenses.unfree;
    platforms = [ "x86_64-linux" ];
    mainProgram = "dkr-r";
  };
}
