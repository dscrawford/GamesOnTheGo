# hactool at TotK Recomp's pin and patches: stock 1.4.0 refuses the BKTR layout of
# newer cumulative updates (BOTW 1.9.0); MNG_TITLE_KEYS names the tickets' title keys.
{ hactool, fetchFromGitHub }:
hactool.overrideAttrs {
  version = "1.4.0-unstable-1d64a83";
  src = fetchFromGitHub {
    owner = "SciresM";
    repo = "hactool";
    rev = "1d64a83450e025622f3468c28fc4164dad2c5ef6";
    hash = "sha256-PzZ1QAbgyXAjWQ0OEM1cbcojSUdfCLpEggxjWBe6vlY=";
  };
  patches = [
    ./portable.patch
    ./mbedtls-asm-clobbers.patch
  ];
}
