# The Linux kit (tools/make_linux_kit.py) from the pins in its tools/deps.json:
# the Steam Runtime "sniper" sysroot files the game compiles and links against,
# and a static zstd. ULTRS_LINUX_KIT_ZIP hands it to setup.
{
  runCommand,
  fetchurl,
  python3,
  llvm,
  src,
}:
let
  sniper = fetchurl {
    url = "https://repo.steampowered.com/steamrt-images-sniper/snapshots/3.0.20261021.266025/com.valvesoftware.SteamRuntime.Sdk-amd64%2Ci386-sniper-sysroot.tar.gz";
    sha256 = "8f71947035f97925a311b2ed753f22efcf2f13d6f1631945b8e537f8903ce2cf";
  };
  zstd = fetchurl {
    url = "https://github.com/facebook/zstd/releases/download/v1.5.7/zstd-1.5.7.tar.gz";
    sha256 = "eb33e51f49a15e023950cd7825ca74a4a2b43db8354825ac24fc1b7ee09e6fa3";
  };
in
runCommand "ultrs-linux-kit-3.0.20261021" { nativeBuildInputs = [ python3 ]; } ''
  mkdir $out
  cp -r ${src} src && chmod -R u+w src
  ULTRS_LLVM=${llvm}/bin python3 src/tools/make_linux_kit.py \
    --sniper ${sniper} --zstd ${zstd} --out $out/ultrs-linux-kit.zip
''
