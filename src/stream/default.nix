# gotg-stream-session: the picker as a streaming backend's app.
# `picker = null` leaves gotg-ui to GOTG_PICKER, which is how the check runs it.
{
  lib,
  writeShellApplication,
  jq,
  coreutils,
  gotg-ui ? null,
}:
writeShellApplication {
  name = "gotg-stream-session";
  runtimeInputs = [
    jq
    coreutils
  ]
  ++ lib.optional (gotg-ui != null) gotg-ui;
  text = builtins.readFile ./gotg-stream-session.sh;
}
