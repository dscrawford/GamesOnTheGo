# A personal stream host's backend: Sunshine, the session launcher it runs,
# and openssl, as one tree a single root can keep.
{
  symlinkJoin,
  sunshine,
  openssl,
  stream-session,
}:
symlinkJoin {
  name = "gotg-stream-backend-${sunshine.version}";
  paths = [
    sunshine
    stream-session
    (openssl.bin or openssl)
  ];
  passthru = { inherit sunshine; };
}
