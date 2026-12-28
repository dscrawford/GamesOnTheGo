# SDL2 itself, not sdl2-compat, for Wave Race 64: Recompiled only.
#
# The port polls input from the game thread as well as the main one, and
# sdl2-compat's SDL_NumJoysticks frees and replaces a shared list unlocked, so
# the two double-free it and glibc aborts within minutes (upstream issue #27,
# PR #39). SDL2's own takes the joystick lock, and calls XInitThreads. Sound
# and devices are as in pkgs/sdl3.nix's game build, less ALSA (its 2.32 code
# no longer compiles against alsa-lib 1.2.16): PulseAudio, X11
# and Wayland, udev and libusb for pads.
{
  lib,
  stdenv,
  fetchurl,
  cmake,
  pkg-config,
  wayland-scanner,
  libx11,
  libxcb,
  libxext,
  libxcursor,
  libxi,
  libxrandr,
  libxfixes,
  libxscrnsaver,
  wayland,
  wayland-protocols,
  libxkbcommon,
  libpulseaudio,
  systemdLibs,
  libusb1,
  dbus,
  libGL,
}:
let
  # Loaded with dlopen at run time, so they go on the RPATH.
  dlopened = [
    libGL
    systemdLibs
    libxkbcommon
  ];
in
stdenv.mkDerivation (finalAttrs: {
  pname = "SDL2";
  version = "2.32.10";

  src = fetchurl {
    url = "https://github.com/libsdl-org/SDL/releases/download/release-${finalAttrs.version}/SDL2-${finalAttrs.version}.tar.gz";
    hash = "sha256-X1mTxTDwhFNcZaaHnpsmrUQRabPiXXidgyhwQKnKUWU=";
  };

  nativeBuildInputs = [
    cmake
    pkg-config
    wayland-scanner
  ];

  buildInputs = [
    libx11
    libxcb
    libxext
    libxcursor
    libxi
    libxrandr
    libxfixes
    libxscrnsaver
    wayland
    wayland-protocols
    libxkbcommon
    libpulseaudio
    systemdLibs
    libusb1
    dbus
    libGL
  ];

  cmakeFlags = [
    # sdl2.pc joins these onto its prefix, so absolute ones break it.
    "-DCMAKE_INSTALL_LIBDIR=lib"
    "-DCMAKE_INSTALL_INCLUDEDIR=include"
    (lib.cmakeBool "SDL_STATIC" false)
    (lib.cmakeBool "SDL_TEST" false)
    (lib.cmakeBool "SDL_X11_SHARED" false)
    (lib.cmakeBool "SDL_WAYLAND_SHARED" false)
    (lib.cmakeBool "SDL_WAYLAND_LIBDECOR" false)
    (lib.cmakeBool "SDL_PULSEAUDIO_SHARED" false)
    (lib.cmakeBool "SDL_ALSA" false)
    (lib.cmakeBool "SDL_PIPEWIRE" false)
    (lib.cmakeBool "SDL_JACK" false)
    (lib.cmakeBool "SDL_IBUS" false)
    (lib.cmakeBool "SDL_HIDAPI_LIBUSB_SHARED" false)
  ];

  postFixup = ''
    for lib in $out/lib/libSDL2-2.0.so.*.*; do
      patchelf --add-rpath ${lib.makeLibraryPath dlopened} "$lib"
    done
  '';

  meta = {
    description = "SDL2 proper, for the one port that sdl2-compat breaks";
    homepage = "https://libsdl.org";
    license = lib.licenses.zlib;
    platforms = lib.platforms.linux;
  };
})
