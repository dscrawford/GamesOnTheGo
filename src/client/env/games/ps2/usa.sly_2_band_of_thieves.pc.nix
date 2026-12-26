# Sly 2: Band of Thieves on SafeHouse, the native port off the Sly decomps, not PCSX2.
{ helpers, gotgPkgs, ... }:
helpers.safehousePort {
  emulator = gotgPkgs.safehouse;
  game = "sly2";
}
