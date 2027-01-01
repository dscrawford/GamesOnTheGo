# PengVIn's own flake at a fixed rev of the maintainer's unstable branch, with the
# inputs its flake.lock pins: pengvin is built as upstream builds it. fetchTree, not a
# flake input, so nix/tools.nix stays { pkgs }; not IFD, so CI's plan evaluates it.
let
  # The pin, and all a bump touches. rev is what the maintainer's signed
  # rad/sigrefs names for refs/heads/<branch> (check it as get-pengvin.sh does).
  pin = {
    branch = "unstable";
    rev = "1188c08fb99caebf284a2c0707f519e188a2c83e";
    narHash = "sha256-ExOD66avdZfXj4/qK60h9K/zkyi75Iv+yLIebJtW6FY=";
  };
  system = "x86_64-linux";
  src = builtins.fetchTree {
    type = "git";
    url = "https://oak.radicle.garden/z2K8fticzSEZb5PF9YDFk2GHY3V3b.git";
    ref = "refs/namespaces/z6MkkqggdCL9gzKmDcrEYVjT4NW5TbB8E6jmkrnW34sj9oih/refs/heads/${pin.branch}";
    inherit (pin) rev narHash;
    shallow = true;
  };
  lock = builtins.fromJSON (builtins.readFile "${src}/flake.lock");
  # An input reference: a node's name, or a `follows` path from the root.
  resolve =
    ref:
    if builtins.isList ref then
      builtins.foldl' (key: name: resolve lock.nodes.${key}.inputs.${name}) lock.root ref
    else
      ref;
  flakeOf =
    key: source:
    let
      inputs = builtins.mapAttrs (_: ref: nodes.${resolve ref}) (lock.nodes.${key}.inputs or { });
      self = (import "${source}/flake.nix").outputs (inputs // { inherit self; }) // {
        inherit (source) outPath rev narHash;
      };
    in
    self;
  nodes = builtins.mapAttrs (
    key: node:
    if key == lock.root then flakeOf key src else flakeOf key (builtins.fetchTree node.locked)
  ) lock.nodes;
  flake = nodes.${lock.root};
in
{
  inherit src;
  # Upstream's nixpkgs, for what is built to load into its pengvin (one glibc).
  pkgs = import nodes.${resolve lock.nodes.${lock.root}.inputs.nixpkgs} { inherit system; };
  inherit (flake.packages.${system}) pengvin;
}
