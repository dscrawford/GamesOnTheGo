# Super Mario Sunshine's Kuribo mods. A mod is not an emulator shape — it
# changes a single game's own files — so it lives beside the other mods rather
# than with the launchers.
{ pkgs }:
{
  # The official BetterSunshineEngine release. Both Sunshine variants install it:
  # BSMSO ships its own copy of the module, byte-identical to this one, and names
  # BSE its "required parent".
  betterSunshineEngine = pkgs.fetchzip {
    url = "https://github.com/DotKuribo/BetterSunshineEngine/releases/download/v4.0.0/BetterSunshineEngine_RELEASE.zip";
    hash = "sha256-haAhVj5sg/xpLXhWDphBFAgeJp89bhxR4N1KR4nFedw=";
    stripRoot = true;
  };

  # Super Mario Sunshine carrying Kuribo modules — shared by the `bse` and
  # `bsmso` variants, which differ only in which files go onto the disc.
  kuriboSunshineDisc =
    args:
    (import ./modded-disc.nix { inherit pkgs; }).moddedDisc (
      args // { disc = "super_mario_sunshine"; }
    );
}
