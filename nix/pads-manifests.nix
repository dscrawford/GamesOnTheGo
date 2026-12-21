# Every environment's pads.json, {attr: manifest}, read off the packages
# unbuilt: what the pads-golden test runs the client's writers against.
{ lib, packages }:
lib.mapAttrs (_: p: p.pads.manifest // lib.optionalAttrs p.pads.nativePort { nativePort = true; }) (
  lib.filterAttrs (
    name: p: lib.hasPrefix "env-" name && (p.pads.manifest or null) != null
  ) packages
)
