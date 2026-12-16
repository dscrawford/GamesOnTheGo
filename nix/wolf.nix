# The cluster host's streaming runner, in one place: Wolf (games-on-whales),
# its process runner, one Wolf pod per user (docs/streaming-plan.md,
# "Cluster host"). Wolf is not in nixpkgs, so the pod runs upstream's image,
# pinned here; the GOTG side reaches it through the PVC's /nix. Swapping the
# runner is this file, src/stream-host/wolf.sh and the image line in the
# manifest.
{ fetchurl }:
rec {
  # The image's org.opencontainers.image.revision; the default config below
  # is read at the same commit, so its [gstreamer] pipelines match the binary.
  revision = "1794ab4444981d4e03f71ab729f3a1d2cafcdf4b";
  image = "ghcr.io/games-on-whales/wolf@sha256:1e90e85a0527ea399e239efc9a1331d7fd702045c8540ec8cf0c816fdf090aa8";
  defaultConfig = fetchurl {
    url = "https://raw.githubusercontent.com/games-on-whales/wolf/${revision}/src/moonlight-server/state/default/config.include.toml";
    hash = "sha256-H3kp7hgESvgJq8ZFM9h2SrN6Yd7HYwK8WgcNrjJPj8A=";
  };
}
