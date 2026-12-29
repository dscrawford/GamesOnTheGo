# The art warmer alone, for the cluster's CronJob: warm.py and the two
# resolvers it imports, laid out as in the client so DEFAULT_PLAYLISTS
# (../data beside steam/) holds.
{
  lib,
  runCommand,
  makeWrapper,
  python3,
}:

runCommand "gotg-art-warm-0.1.0"
  {
    nativeBuildInputs = [ makeWrapper ];
    passthru.version = "0.1.0";
    meta = {
      description = "Fills the GOTG service's art cache, slowly and resumably";
      mainProgram = "gotg-art-warm";
      license = lib.licenses.mit;
    };
  }
  ''
    share=$out/share/gotg-art-warm
    mkdir -p $share/steam $share/data $out/bin
    cp ${../src/client/steam/warm.py} $share/steam/warm.py
    cp ${../src/client/steam/artwork.py} $share/steam/artwork.py
    cp ${../src/client/steam/libretro.py} $share/steam/libretro.py
    cp -r ${../src/client/steam/art} $share/steam/art
    cp ${../src/client/data/libretro-playlists.json} $share/data/libretro-playlists.json
    makeWrapper ${lib.getExe python3} $out/bin/gotg-art-warm --add-flags $share/steam/warm.py
    $out/bin/gotg-art-warm --help >/dev/null
  ''
