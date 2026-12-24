# MP4DX, Mario Party 4's item expansion (gamebanana.com/mods/546878).
{ pkgs }:
{
  # store/ from the 2.0.3 release; main.dol already carries the Gecko code.
  # RAR 7 compression, which 7-Zip and libarchive refuse.
  mario4Dx =
    let
      version = "2.0.3";
    in
    pkgs.runCommand "mp4dx-${version}"
      {
        src = pkgs.fetchurl {
          url = "https://gamebanana.com/dl/1574754";
          name = "mp4dx_203.rar";
          hash = "sha256-UAeOegEu9SrdFqLnxyR+fHJJkKjGN3Zx6kOcRXJrsk0=";
        };
        nativeBuildInputs = [ pkgs.unrar ];
        passthru = { inherit version; };
      }
      ''
        unrar x -idq "$src" 'store/*' .
        mv store $out
      '';
}
