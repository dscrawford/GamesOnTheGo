# Rainchus' Mp3-Combination v0.4.8 (patcher.zip): the BPS patches for the 3-game
# (MP3+MP2+MP1) and 2-game (MP3+MP2) combined ROMs, applied at launch.
{ fetchzip }:
let
  version = "0.4.8";
  release = fetchzip {
    url = "https://github.com/Rainchus/Mp3-Combination/releases/download/v${version}/patcher.zip";
    stripRoot = false;
    hash = "sha256-THCZtwhgMG47G9nZSHxZZivdVCGloW2geAaSLnQQSBk=";
  };
in
{
  inherit version;
  combo = "${release}/mp3-mp2-mp1-combo.bps";
  combo-mp2 = "${release}/mp3-mp2-combo.bps";
}
