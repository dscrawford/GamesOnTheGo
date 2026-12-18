# A personal stream host's backend: Sunshine, the session launcher it runs,
# openssl, gamescope for a streamed game and pactl for its sink, as one tree
# a single root can keep.
{
  symlinkJoin,
  sunshine,
  openssl,
  gamescope,
  pulseaudio,
  stream-session,
}:
symlinkJoin {
  name = "gotg-stream-backend-${sunshine.version}";
  paths = [
    sunshine
    stream-session
    (openssl.bin or openssl)
    gamescope
  ];
  # pactl alone: the rest of pulseaudio's bin is a daemon nobody here wants.
  postBuild = ''
    ln -s ${pulseaudio}/bin/pactl $out/bin/pactl
  '';
  passthru = { inherit sunshine; };
}
