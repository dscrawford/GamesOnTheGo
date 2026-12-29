# Sly 3: Honor Among Thieves on SafeHouse, the native port off the Sly decomps, not PCSX2.
{ helpers, gotgPkgs, ... }:
helpers.safehousePort {
  emulator = gotgPkgs.safehouse;
  game = "sly3";
}
