# OpenRAC: native Ratchet & Clank and Going Commando ports off the R&C decomps.
# The game programs and their stdlib-only Python extractor come out of the
# launcher's .deb; the Tauri launcher, which updates itself, and its bundled
# Python are left out. The games need only libc and dlopen the rest.
{
  lib,
  stdenv,
  fetchurl,
  dpkg,
  autoPatchelfHook,
  makeWrapper,
  python3,
  libglvnd,
  vulkan-loader,
  libxkbcommon,
  wayland,
  libdecor,
  libx11,
  libxext,
  libxrandr,
  libxcursor,
  libxi,
  libxfixes,
  libxscrnsaver,
  libxtst,
  libdrm,
  libgbm,
  dbus,
  alsa-lib,
  libpulseaudio,
  pipewire,
  udev,
  fribidi,
  libthai,
}:
let
  # dlopened by soname by the statically linked SDL3 and the renderer.
  runtimeLibs = [
    libglvnd
    vulkan-loader
    libxkbcommon
    wayland
    libdecor
    libx11
    libxext
    libxrandr
    libxcursor
    libxi
    libxfixes
    libxscrnsaver
    libxtst
    libdrm
    libgbm
    dbus
    alsa-lib
    libpulseaudio
    pipewire
    udev
    fribidi
    libthai
  ];
in
stdenv.mkDerivation (finalAttrs: {
  pname = "openrac";
  version = "1.2.0";

  src = fetchurl {
    url =
      "https://github.com/OpenRAC/OpenRAC/releases/download/"
      + "launcher-v${finalAttrs.version}/OpenRAC.Launcher_${finalAttrs.version}_amd64.deb";
    hash = "sha256-8PViXKXIsigivReZGIcAjxJBh1X1uAxOHnt3YffNodI=";
  };

  nativeBuildInputs = [
    dpkg
    autoPatchelfHook
    makeWrapper
  ];
  # The dlopen notes autoPatchelf reads put these on RUNPATH.
  buildInputs = [ stdenv.cc.cc.lib ] ++ runtimeLibs;
  # Steam and GLES 1 are optional to SDL, which goes on without them.
  autoPatchelfIgnoreMissingDeps = [
    "libsteam_api.so"
    "libGLES_CM.so.1"
  ];

  unpackCmd = "dpkg-deb -x $curSrc root";
  sourceRoot = "root/usr/lib/OpenRAC Launcher/openrac";

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall
    share=$out/share/openrac
    mkdir -p $share $out/bin
    # The tools find each other and games/*.json by this layout, so it is kept.
    cp -r STANDALONE extractor games launcher port tools $share/
    find $share -name __pycache__ -type d -prune -exec rm -rf {} +
    for game in rac1-ntsc rac1-pal rac1-pal1 rac1-jp rac2-ntsc rac2-ntsc2 rac2-pal; do
      ln -s $share/port/build/release/openrac-$game $out/bin/openrac-$game
    done
    # Not -I: the scripts import from their own directory. Workers read the env var.
    makeWrapper ${python3.interpreter} $out/bin/openrac-disc-files \
      --set PYTHONDONTWRITEBYTECODE 1 --add-flags "-E -s -B $share/tools/extractor.py"
    makeWrapper ${python3.interpreter} $out/bin/openrac-extract \
      --set PYTHONDONTWRITEBYTECODE 1 --add-flags "-E -s -B $share/extractor/extract.py"
    runHook postInstall
  '';

  # The extractor is run by a newer Python than the one upstream bundles.
  doInstallCheck = true;
  installCheckPhase = ''
    $out/bin/openrac-disc-files --help >/dev/null
    $out/bin/openrac-extract --help >/dev/null
  '';

  meta = {
    description = "Native PC ports of Ratchet & Clank and Going Commando";
    homepage = "https://github.com/OpenRAC/OpenRAC";
    # Port and launcher GPL-3.0+, decomps GPL-3.0 or MIT, extractor MIT
    # (upstream LICENSE.md); none of them covers the games.
    license = with lib.licenses; [
      gpl3Plus
      mit
    ];
    platforms = [ "x86_64-linux" ];
    mainProgram = "openrac-rac1-ntsc";
  };
})
