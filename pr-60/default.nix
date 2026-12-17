# Wolf's compositor (gst-wayland-display at Wolf 1794ab4's pin), to run headless in a sandbox.
{ pkgs ? import (builtins.getFlake "/workspace/GamesOnTheGo").inputs.nixpkgs { system = "x86_64-linux"; } }:
pkgs.rustPlatform.buildRustPackage {
  pname = "gst-wayland-display";
  version = "016b4fc";
  src = /workspace/gst-wayland-display;
  cargoLock = {
    lockFile = /workspace/gst-wayland-display/Cargo.lock;
    allowBuiltinFetchGit = true;
  };
  nativeBuildInputs = with pkgs; [ pkg-config rustPlatform.bindgenHook ];
  buildInputs = with pkgs; [ gst_all_1.gstreamer gst_all_1.gst-plugins-base libinput libxkbcommon udev wayland libgbm libdrm mesa libglvnd pixman seatd ];
  cargoBuildFlags = [ "-p" "gst-plugin-wayland-display" ];
  doCheck = false;
}
