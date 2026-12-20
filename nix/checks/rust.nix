# The Rust workspace -- gotg-pads, gotg-killswitch, gotg-kwin-output -- in one
# pass: rustfmt's check, clippy with warnings as errors, and every crate's
# tests, over dependencies built once per Cargo.lock (rust/default.nix). The
# packages themselves run no tests; this is the gate.
{ pkgs, crane }:
let
  inherit (import ../tools.nix { inherit pkgs; }) sdl3s;
in
(import ../../rust { inherit pkgs crane sdl3s; }).check
