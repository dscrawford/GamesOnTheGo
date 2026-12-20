{
  lib,
  # rust/default.nix: crane, with the workspace's dependencies prebuilt.
  rustWorkspace,
}:

rustWorkspace.crate "gotg-kwin-output" {
  meta = {
    description = "Make and hold a KWin virtual output for a streamed game's session";
    mainProgram = "gotg-kwin-output";
    platforms = lib.platforms.linux;
  };
}
