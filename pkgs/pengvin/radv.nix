# The patched RADV `pengvin setup` builds into the player's deps folder
# (apps/pengvin/src/setup/mesa.rs), built here so no launch compiles Mesa:
# the Mesa commit it pins, its patches/mesa.patch, its meson flags.
{
  pkgs,
  src,
}:
let
  inherit (pkgs) lib;
  pins = builtins.readFile "${src}/crates/pengvin-core/src/mesa.rs";
  pinned = name: lib.head (builtins.match ".*pub const ${name}: &str = \"([^\"]+)\";.*" pins);
  rev = "fec8830e9c94b1d67f3d8469467d5529fb2978cd";
  patch = "${src}/patches/mesa.patch";
in
# A PengVIn that moves its Mesa pin fails here, not in a launch.
assert pinned "COMMIT" == rev;
pkgs.stdenv.mkDerivation {
  pname = "pengvin-radv";
  version = lib.removePrefix "mesa-" (pinned "TAG");

  src = pkgs.fetchFromGitLab {
    domain = "gitlab.freedesktop.org";
    owner = "mesa";
    repo = "mesa";
    inherit rev;
    hash = "sha256-wOftyyAhQT/gtCZrmVPnqkSPvUKJlSExTe0++5MZj44=";
  };
  patches = [ patch ];

  nativeBuildInputs = with pkgs; [
    meson
    ninja
    pkg-config
    (python3.withPackages (p: [
      p.mako
      p.pyyaml
      p.packaging
    ]))
    glslang
    flex
    bison
    wayland-scanner
  ];
  # Upstream flake.nix's mesaLibs.
  buildInputs = with pkgs; [
    elfutils
    expat
    libdrm
    libx11
    libxau
    libxcb
    libxdmcp
    libxext
    libxrandr
    libxrender
    libxshmfence
    systemd
    wayland
    wayland-protocols
    xorgproto
    zlib
    zstd
  ];

  # Driver::flags for RADV, but x86-64-v3 (PengVIn's floor, as its released
  # binary) where setup says -march=native, and nixpkgs' libdrm, not a wrap.
  mesonBuildType = "release";
  # nixpkgs' hook enables every auto feature (glvnd, then no GLX to serve); setup leaves them auto.
  mesonAutoFeatures = "auto";
  mesonFlags = [
    "-Dc_args=-march=x86-64-v3"
    "-Dcpp_args=-march=x86-64-v3"
    "-Db_ndebug=true"
    "-Dvulkan-drivers=amd"
    "-Dgallium-drivers="
    "-Dplatforms=x11,wayland"
    "-Dllvm=disabled"
    "-Dgles1=disabled"
    "-Dgles2=disabled"
    "-Dopengl=false"
    "-Dgbm=disabled"
    "-Dglx=disabled"
    "-Degl=disabled"
    "-Dvideo-codecs="
    "-Dvulkan-layers="
    "-Dtools="
    "-Ddisplay-info=disabled"
    "-Dspirv-tools=disabled"
    # Setup's is a hash of the patched tree; one of the patch keys the cache as well.
    "-Dradv-build-id=${builtins.hashFile "sha1" patch}"
  ];

  doCheck = false;

  meta = {
    description = "Mesa's RADV with PengVIn's patch (VK_PENGVIN)";
    homepage = "https://app.radicle.xyz/nodes/oak.radicle.garden/rad:z2K8fticzSEZb5PF9YDFk2GHY3V3b";
    license = with lib.licenses; [
      mit
      gpl3Plus
    ];
    platforms = [ "x86_64-linux" ];
  };
}
