# DKR-R with network (`gotg play n64/usa.diddy_kong_racing_rev1 online`): the
# port's launcher, for DKR-R Online lobbies, the Mod Library and Discord cloud
# saves. Starting this is the player asking for the network. From the start
# the Mod Store fetches its catalogue and friend presence connects; see
# docs/ports.md for every host. Same saves as the offline launch.
{ ... }:
{
  title = "Diddy Kong Racing (DKR-R Online)";
  bin = "dkr-r";
  savesOf = "env-n64-usa_diddy_kong_racing_rev1";
  # No --rom, so the launcher opens; it finds the copy of the ROM the port
  # stored, which a missing one is put in place as.
  args = [
    "--config"
    "{saves}/dkr-r"
  ];
}
