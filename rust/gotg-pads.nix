{
  lib,
  # rust/default.nix: crane, with the workspace's dependencies prebuilt.
  rustWorkspace,
  sdl3,
}:

rustWorkspace.crate "gotg-pads" {
  # The workspace's dependencies link the overlay's SDL; against this
  # joystick-only one, sdl3-sys's build script runs again and nothing else does.
  buildInputs = [ sdl3 ];

  meta = {
    description = "Report the controllers SDL can see, as JSON";
    mainProgram = "gotg-pads";
    platforms = lib.platforms.linux;
  };
}
