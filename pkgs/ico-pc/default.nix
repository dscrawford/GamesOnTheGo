# ico-pc: ICO run natively off the ico decomp, upstream's Linux tarball patched
# onto nixpkgs like pkgs/burnout3. The game keeps everything it writes in
# SDL's pref dir; beside the binary it only reads (logs fall back by itself).
{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  makeWrapper,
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
  libxinerama,
  libxrender,
  libxfixes,
  libxtst,
  libxscrnsaver,
  alsa-lib,
  libpulseaudio,
  pipewire,
  udev,
  dbus,
}:
let
  # dlopened by soname: GL, Vulkan and X11 by ico_pc, the rest by SDL3. libcurl is
  # left out on purpose: it is only RetroAchievements' sign-in, and without it the
  # game makes no internet connection at all.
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
    libxinerama
    libxrender
    libxfixes
    libxtst
    libxscrnsaver
    alsa-lib
    libpulseaudio
    pipewire
    udev
    dbus
  ];
in
stdenv.mkDerivation (finalAttrs: {
  pname = "ico-pc";
  version = "0.12.8";

  src = fetchurl {
    url =
      "https://github.com/nathanialf/ico-pc/releases/download/v${finalAttrs.version}/"
      + "ico-pc-v${finalAttrs.version}-linux.tar.gz";
    # Upstream publishes no .sha256 for this tarball (only for the AppImage); TOFU.
    hash = "sha256-rI8Q5P57Q6SN58nu7g3pV/WiYC3GrngXfUqT+Oe93JQ=";
  };

  nativeBuildInputs = [
    autoPatchelfHook
    makeWrapper
  ];
  buildInputs = [ stdenv.cc.cc.lib ] ++ runtimeLibs;
  # SDL3's optional ones; the game draws with Vulkan or GL and has no Steam API.
  autoPatchelfIgnoreMissingDeps = [
    "libsteam_api.so"
    "libGLES_CM.so.1"
  ];

  dontConfigure = true;
  dontBuild = true;
  # The link map is read at run time for crash reports; keep the symbols too.
  dontStrip = true;

  # ico_pc reads ico_pc.map, ico-pc.ini and textures/, models/ beside /proc/self/exe.
  installPhase = ''
    runHook preInstall
    mkdir -p $out/share/ico-pc $out/bin
    cp -r ico_pc libSDL3.so.0 ico_pc.map ico-pc.ini textures models docs \
      LICENSE NOTICES.txt THIRD_PARTY.md VERSION.txt $out/share/ico-pc/
    makeWrapper $out/share/ico-pc/ico_pc $out/bin/ico-pc \
      --suffix LD_LIBRARY_PATH : ${lib.makeLibraryPath runtimeLibs}
    runHook postInstall
  '';

  meta = {
    description = "Native PC port of ICO (European, Japanese, Korean, US and Asian PS2 discs)";
    homepage = "https://github.com/nathanialf/ico-pc";
    # Upstream calls all its source MIT, the decompiled game code (ico2/) included;
    # like the other decomp ports here, that code is taken as not relicensable.
    license = lib.licenses.unfree; # disc image supplied by the player
    platforms = [ "x86_64-linux" ];
    mainProgram = "ico-pc";
  };
})
