# A personal stream host's backend: Sunshine, the session launcher it runs,
# openssl, gamescope for a streamed game, pactl for its sink and, for a
# Plasma host, the holder of its virtual output, as one tree a single root
# can keep.
{
  symlinkJoin,
  sunshine,
  openssl,
  gamescope,
  pulseaudio,
  mesa,
  stream-session,
  gotg-kwin-output,
}:
let
  foreignGl = import ../src/client/env/foreign-gl.nix { inherit mesa; };
in
symlinkJoin {
  name = "gotg-stream-backend-${sunshine.version}";
  paths = [
    sunshine
    stream-session
    (openssl.bin or openssl)
    gamescope
    gotg-kwin-output
  ];
  # pactl alone: the rest of pulseaudio's bin is a daemon nobody here wants.
  # On SteamOS (`gotg stream run` sources foreign-gl.sh) Sunshine encodes
  # through VA-API, whose loader nixpkgs points at /run/opengl-driver too.
  postBuild = ''
    ln -s ${pulseaudio}/bin/pactl $out/bin/pactl
    mkdir -p $out/share/gotg
    echo ${foreignGl.path} >$out/share/gotg/foreign-gl
    cat >$out/share/gotg/foreign-gl.sh <<'EOF'
    ${foreignGl.guarded}
    if [ -n "''${LIBGL_DRIVERS_PATH:-}" ] && { [ "''${GOTG_FOREIGN_GL:-0}" = 1 ] || [ ! -e /run/opengl-driver ]; }; then
      export LIBVA_DRIVERS_PATH="$LIBGL_DRIVERS_PATH"
    fi
    EOF
  '';
  passthru = { inherit sunshine; };
}
