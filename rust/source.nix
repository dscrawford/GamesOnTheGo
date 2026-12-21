# The workspace as the builds see it: the manifests and the crates, never a
# checkout's target/ directory.
{ lib, runCommand }:
let
  inherit (lib) fileset;
  manifests = fileset.unions [
    ./Cargo.toml
    ./Cargo.lock
    ./rustfmt.toml
    (fileset.fileFilter (f: f.name == "Cargo.toml") ./crates)
  ];
in
{
  workspace = fileset.toSource {
    root = ./.;
    fileset = fileset.union manifests ./crates;
  };

  # One crate's sources and every member's manifest. Cargo needs the others
  # to have a target, so they get an empty lib.rs: an edit to the kill switch
  # then leaves gotg-pads, and every launcher that names it, the same drvPath.
  crate =
    name:
    runCommand "${name}-src"
      {
        src = fileset.toSource {
          root = ./.;
          fileset = fileset.union manifests (./crates + "/${name}");
        };
      }
      ''
        cp -r $src $out
        chmod -R u+w $out
        for member in $out/crates/*; do
          [ -d "$member/src" ] || { mkdir "$member/src"; : >"$member/src/lib.rs"; }
        done
      '';
}
