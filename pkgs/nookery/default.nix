# Nookery 1.0, the Animal Crossing port off ac-decomp (ACGC-PC-Port until 1.0),
# on aurora like melee-pc. Its AppImage is patched onto nixpkgs' libraries;
# SDL3 is linked in and dlopens its windowing and audio stack.
{
  lib,
  stdenv,
  fetchurl,
  appimageTools,
  autoPatchelfHook,
  makeWrapper,
  openssl,
  libpng,
  sqlite,
  freetype,
  vulkan-loader,
  libglvnd,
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
  alsa-lib,
  libpulseaudio,
  udev,
  libusb1,
  dbus,
  pipewire,
  libdrm,
}:
let
  pname = "nookery";
  version = "1.0.0";
  src = fetchurl {
    url =
      "https://github.com/flyngmt/Nookery/releases/download/"
      + "v${version}/Nookery-v${version}-linux-x86_64.AppImage";
    hash = "sha256-7z5vrIierpnTRypctlvFvgk2MoDkMJnU77gs7hfQP00=";
  };
  extracted = appimageTools.extract { inherit pname version src; };
  # Nookery#144: towns segfault at load in mRF_CheckBeastRoad on the island's
  # placeholder block, which has no collision (r12 == 0); its setup at vaddr
  # 0xcaad70 is rewritten, into the dead padding after it, to skip such a block.
  beastRoad = {
    offset = 13278576;
    was = "488d0d29599fff44896c241c0fb6c0c74424400000000048c744243800000000488d3481eb18662e0f1f840000000000";
    now = "44896c241c4d85e40f848a010000488d0d1b599fff0fb6c031d2895424404889542438488d3481eb150f1f8000000000";
  };
  dlopened = [
    vulkan-loader
    libglvnd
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
    alsa-lib
    libpulseaudio
    udev
    libusb1
    dbus
    pipewire
    libdrm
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
    openssl
    libpng
    sqlite
    freetype
    stdenv.cc.cc.lib
  ]
  ++ dlopened;

  # The Steam overlay and the OpenGL ES 1 soname: SDL3 looks for both and
  # does without either. Rendering is Vulkan.
  autoPatchelfIgnoreMissingDeps = [
    "libsteam_api.so"
    "libGLES_CM.so.1"
  ];

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall
    mkdir -p $out/share/nookery
    # res/ and the pipeline cache are found beside /proc/self/exe.
    cp -r usr/bin/. $out/share/nookery/
    chmod +x $out/share/nookery/Nookery
    # Before autoPatchelf, which may move the file's offsets.
    exe=$out/share/nookery/Nookery
    found="$(od -An -tx1 -v -j ${toString beastRoad.offset} -N 48 "$exe" | tr -d ' \n')"
    if [ "$found" != "${beastRoad.was}" ]; then
      echo "nookery: mRF_CheckBeastRoad is not the 1.0.0 bytes; refusing to patch" >&2
      exit 1
    fi
    printf "$(echo ${beastRoad.now} | sed 's/../\\x&/g')" |
      dd of="$exe" bs=1 seek=${toString beastRoad.offset} conv=notrunc status=none
    makeWrapper $out/share/nookery/Nookery $out/bin/nookery \
      --suffix LD_LIBRARY_PATH : ${lib.makeLibraryPath dlopened}
    runHook postInstall
  '';

  meta = {
    description = "Native port of Animal Crossing (GameCube) on ac-decomp and aurora";
    homepage = "https://github.com/flyngmt/Nookery";
    # Decompiled game code, not relicensable: unfree is the honest label.
    license = lib.licenses.unfree;
    platforms = [ "x86_64-linux" ];
    mainProgram = "nookery";
  };
}
