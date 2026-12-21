# Party Board, the native Mario Party 4 port off mariopartyrd/marioparty4, on
# aurora like melee-pc. zeranemesis' fork: upstream publishes no Linux build
# and has no audio yet (partyboard#14).
#
# The release AppImage, pinned by sha256 and patched onto nixpkgs, as
# melee-pc is. From source is feasible (CMake; aurora, musyx and libco are
# submodules) but aurora fetches its own Dawn, SDL3 and nod prebuilts and
# nlohmann_json, mbedtls and rcheevos mid-build: a fixed-output derivation's
# worth of network for a binary the fork already publishes for Linux.
#
# Built for x86-64-v3 (AVX2): the Deck and anything since Haswell/Zen 1;
# older CPUs stop with glibc's "CPU ISA level is lower than required".
#
# It ships no game data: the decomp's code reads every asset from the
# player's own disc, passed with --disc-image at launch.
{
  lib,
  stdenv,
  fetchurl,
  appimageTools,
  autoPatchelfHook,
  makeWrapper,
  openssl,
  curl,
  libpng,
  sqlite,
  freetype,
  zlib,
  zstd,
  fribidi,
  libthai,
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
  pname = "partyboard";
  version = "0.21.1";
  src = fetchurl {
    url =
      "https://github.com/zeranemesis/Marioparty4/releases/download/"
      + "v${version}/PartyBoard-v${version}-linux-x86_64.AppImage";
    hash = "sha256-Q4086ppFeSMeBg1ZKPr9cmKvZUNpTNoqvHTtboo2QkA=";
  };
  extracted = appimageTools.extract { inherit pname version src; };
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
    curl
    libpng
    sqlite
    freetype
    zlib
    zstd
    fribidi
    libthai
    stdenv.cc.cc.lib
  ]
  ++ dlopened;

  autoPatchelfIgnoreMissingDeps = [
    "libsteam_api.so"
    "libGLES_CM.so.1"
  ];

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall
    # bin/ and lib/ stay siblings: the binary's rpath is $ORIGIN/../lib and
    # the minigame RELs are dlopened from there.
    mkdir -p $out/share/partyboard
    cp -r usr/bin usr/lib $out/share/partyboard/
    # Ubuntu's curl and TLS stack: nixpkgs' instead, not a half-resolved copy.
    (cd $out/share/partyboard/lib && rm -f lib{brotli,bz2,crypto,curl,ffi,gnutls,gssapi,hogweed,idn2,k5crypto,keyutils,krb5,lber,ldap,nettle,nghttp2,p11-kit,png16,psl,rtmp,sasl2,sqlite3,ssh2,ssl,tasn1,udev,unistring,usb-1.0,zstd}*.so*)
    makeWrapper $out/share/partyboard/bin/partyboard $out/bin/partyboard \
      --suffix LD_LIBRARY_PATH : ${lib.makeLibraryPath dlopened}
    runHook postInstall
  '';

  meta = {
    description = "Native port of Mario Party 4 (GameCube) on the marioparty4 decomp and aurora";
    homepage = "https://github.com/zeranemesis/Marioparty4";
    # Decompiled game code, and the fork states no licence: unfree.
    license = lib.licenses.unfree;
    platforms = [ "x86_64-linux" ];
    mainProgram = "partyboard";
  };
}
