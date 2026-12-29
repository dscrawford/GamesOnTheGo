# Animal Crossing, hosting — `gotg play usa.animal_crossing online-host`: mp's town,
# open to friends on UDP 7777 on every interface (the port has no bind option).
{
  pkgs,
  helpers,
  gotgPkgs,
  ...
}:
import ./usa.animal_crossing.mp.nix { inherit pkgs helpers gotgPkgs; }
// {
  savesOf = "env-gamecube-usa_animal_crossing-mp";
  args = [
    "{saves}/acgc-mp"
    "--host"
    # Play Online fetches the town before it joins; "on" serves a sanitized copy.
    "--town-serve"
    "on"
  ];
}
