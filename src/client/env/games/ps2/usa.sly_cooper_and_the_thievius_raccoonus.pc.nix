# Sly Cooper and the Thievius Raccoonus on SafeHouse (ProjectCane), not PCSX2.
{ helpers, gotgPkgs, ... }:
helpers.safehousePort {
  emulator = gotgPkgs.safehouse;
  game = "sly1";
}
