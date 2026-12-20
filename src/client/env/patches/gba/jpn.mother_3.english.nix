# Mother 3's fan translation (v1.3) as its UPS patch. The `english` variant
# applies it at launch; the browser player gets it from nix/play-patches.nix.
{ fetchzip }:
let
  version = "1.3";
  release = fetchzip {
    url = "https://mother3.fobby.net/MOTHER3_EarthBound2_English_v${version}.zip";
    # Two top-level directories: the release and a __MACOSX litter.
    stripRoot = false;
    hash = "sha256-j1HFtxxdKGcZH6ow2jkFgE6KOA2dw1yQg5HtL4cwbbU=";
  };
in
"${release}/MOTHER3_EarthBound2_English_v${version}/mother3.ups"
