# The cluster host's runner, in one place: upstream Wolf's image (not in
# nixpkgs), process runner, a pod per user (docs/stream-host.md). Swapping it is
# this file, src/stream-host/wolf.sh and the manifest's image line.
{ fetchurl, cudaPackages_12 }:
rec {
  # The image's org.opencontainers.image.revision; the default config below
  # is read at the same commit, so its [gstreamer] pipelines match the binary.
  revision = "1794ab4444981d4e03f71ab729f3a1d2cafcdf4b";
  image = "ghcr.io/games-on-whales/wolf@sha256:1e90e85a0527ea399e239efc9a1331d7fd702045c8540ec8cf0c816fdf090aa8";
  defaultConfig = fetchurl {
    url = "https://raw.githubusercontent.com/games-on-whales/wolf/${revision}/src/moonlight-server/state/default/config.include.toml";
    hash = "sha256-H3kp7hgESvgJq8ZFM9h2SrN6Yd7HYwK8WgcNrjJPj8A=";
  };
  # Without nvrtc GStreamer lacks cudaconvertscale and Wolf falls back to x265.
  # CUDA 12: 13 dropped the 1080 Ti's compute_61.
  nvrtc = cudaPackages_12.cuda_nvrtc.lib;
}
