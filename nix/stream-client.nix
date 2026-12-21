# The device in your hands: nixpkgs' Moonlight, launched the way E5 found it
# works on a Deck (docs/stream-experiments.md, E5).
{
  lib,
  runCommand,
  writeShellScript,
  moonlight-qt,
  mesa,
  bubblewrap,
}:
let
  # A line of live stats in the log every 2 s, for the overlay's Stream section.
  moonlight = moonlight-qt.overrideAttrs (old: {
    patches = (old.patches or [ ]) ++ [
      ./patches/moonlight-stats-log.patch
      # Each seat's clone takes its seat's gamepad slot (docs/stream-controllers.md).
      ./patches/moonlight-seat-slots.patch
    ];
  });
  foreignGl = import ../src/client/env/foreign-gl.nix { inherit mesa; };
  launcher = writeShellScript "gotg-moonlight" ''
    ${foreignGl.guarded}
    # foreign-gl.nix points GL and Vulkan only; Moonlight decodes on VAAPI.
    if [ "''${GOTG_FOREIGN_GL:-0}" = 1 ] || [ ! -e /run/opengl-driver ]; then
      export LIBVA_DRIVERS_PATH=${foreignGl.path}/lib/dri
    fi
    # Steam's overlay wants a libGL.so.1 nix's loader cannot find: Moonlight never starts.
    kept=
    for e in ''${LD_PRELOAD//:/ }; do
      case "$e" in *gameoverlayrenderer*) ;; *) kept="''${kept:+$kept:}$e" ;; esac
    done
    if [ -n "$kept" ]; then export LD_PRELOAD="$kept"; else unset LD_PRELOAD; fi
    # SDL's pipewire output never wakes a Deck's suspended speaker sink: silence.
    export SDL_AUDIO_DRIVER=pulseaudio SDL_AUDIODRIVER=pulseaudio
    exec ${lib.getExe moonlight} "$@"
  '';
in
runCommand "gotg-stream-client-${moonlight.version}" { passthru.moonlight-qt = moonlight; } ''
  mkdir -p $out/bin $out/share/gotg
  ln -s ${launcher} $out/bin/gotg-moonlight
  # Moonlight runs in a /dev/input of its own: the seated clones and nothing else.
  ln -s ${lib.getExe bubblewrap} $out/bin/gotg-bwrap
  echo ${foreignGl.path} >$out/share/gotg/foreign-gl
''
