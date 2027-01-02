# PengVIn: a native Linux runtime for GTA VI over a patched RADV (AMD RDNA 2-4).
# Upstream's package, with what its setup makes in the player's deps folder
# built beside it against the same nixpkgs (RADV loads into its process).
let
  upstream = import ./upstream.nix;
  inherit (upstream) pkgs src;
  # Its pinned nixpkgs makes aws-lc-sys link a system AWS-LC, which upstream's
  # flake does not give it: the build stops in aws-lc-sys's build script.
  pengvin = upstream.pengvin.overrideAttrs (old: {
    buildInputs = old.buildInputs ++ [ pkgs.aws-lc ];
  });
in
pengvin
// {
  radv = import ./radv.nix { inherit pkgs src; };
  deps = import ./deps.nix {
    inherit pkgs src;
    inherit (pengvin) version;
  };
  inherit src;
}
