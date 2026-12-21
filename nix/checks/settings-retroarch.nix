# The RetroArch Shader row, applied by `gotg-killswitch --apply` and measured
# in RetroArch's shaded screenshots: env-n64's own launch on MrBoom (no
# content, nothing copyrighted) under cage on pixman with lavapipe.
{ pkgs, packages }:
let
  env = packages.env-n64;
  lavapipe = "${pkgs.mesa}/share/vulkan/icd.d/lvp_icd.x86_64.json";
  # The env's own RetroArch command line, with MrBoom for the N64 core and
  # its ROM, and screenshots of the shaded frame into the check's directory.
  retroarch = pkgs.writeShellScript "retroarch-mrboom" ''
    # No notifications: they are drawn into the shaded frame too.
    printf '%s = "%s"\n' screenshot_directory "$SHOTS" video_gpu_screenshot true \
      menu_enable_widgets false video_font_enable false \
      >>"$GOTG_RETROARCH_STATE/config/retroarch/gotg.cfg"
    export VK_DRIVER_FILES=${lavapipe}
    exec ${pkgs.retroarch-bare}/bin/retroarch "''${@:1:$#-2}" \
      ${pkgs.libretro.mrboom}/lib/retroarch/cores/mrboom_libretro.so
  '';
in
pkgs.runCommand "check-settings-retroarch"
  {
    nativeBuildInputs = [
      pkgs.cage
      pkgs.imagemagick
      pkgs.util-linux
      pkgs.procps
      packages.gotg-killswitch
    ];
  }
  ''
    fail() {
      echo "FAIL: $*" >&2
      grep -v "Warning\\|keysym\\|^>" launch.log | tail -30 >&2
      tail -40 "$log" >&2 || true
      exit 1
    }
    export HOME=$TMPDIR XDG_RUNTIME_DIR=$TMPDIR/run SHOTS=$TMPDIR/shots
    export GOTG_ENV_STATE=$TMPDIR/state
    mkdir -m 700 -p "$XDG_RUNTIME_DIR" "$SHOTS"
    log=$GOTG_ENV_STATE/config/retroarch/retroarch.log
    table=${env}/share/gotg/settings.json

    WLR_BACKENDS=headless WLR_RENDERER=pixman WLR_LIBINPUT_NO_DEVICES=1 \
      WLR_HEADLESS_OUTPUTS=1 GOTG_RETROARCH_BIN=${retroarch} GOTG_FULLSCREEN=0 \
      setsid cage -- ${env}/bin/gotg-play /nowhere/game.z64 >launch.log 2>&1 &
    for _ in $(seq 120); do
      grep -qs "Network command interface\|network command" "$log" && break
      sleep 1
    done
    grep -qs "Fatal error" "$log" && fail "RetroArch did not start"
    sleep 5

    # A screenshot of the frame as shaded; prints "WxH colours".
    shot() {
      local before
      before=$(ls "$SHOTS" | wc -l)
      printf SCREENSHOT >/dev/udp/127.0.0.1/55355
      for _ in $(seq 40); do
        [ "$(ls "$SHOTS" | wc -l)" -gt "$before" ] && break
        sleep 0.5
      done
      sleep 1
      local f
      f=$(ls -t "$SHOTS" | head -1)
      [ -n "$f" ] || fail "no screenshot for $1"
      cp "$SHOTS/$f" "$TMPDIR/$1.png"
      magick identify -format '%wx%h %k' "$TMPDIR/$1.png"
    }

    declare -A colours
    for v in nearest bilinear crt nearest; do
      said=$(gotg-killswitch --apply "$table" video.shader=$v) || fail "apply $v: $said"
      echo "$said"
      [ "$said" = "video.shader=$v now=$v raw=$(
        case $v in nearest) echo '[0]' ;; bilinear) echo '[1]' ;; crt) echo '[2]' ;; esac
      )" ] || fail "read-back for $v: $said"
      sleep 2
      measured=$(shot "$v")
      echo "$v: $measured"
      colours[$v]=''${measured#* }
    done
    grep -a "Applying shader" "$log"

    [ "''${colours[bilinear]}" -gt $((''${colours[nearest]} * 4)) ] ||
      fail "bilinear blends no more than nearest: ''${colours[bilinear]} vs ''${colours[nearest]}"
    [ "''${colours[crt]}" -gt $((''${colours[nearest]} * 4)) ] ||
      fail "the CRT shader changes nothing: ''${colours[crt]} vs ''${colours[nearest]}"

    mkdir -p $out
    cp "$TMPDIR"/{nearest,bilinear,crt}.png $out/
    echo "nearest ''${colours[nearest]} bilinear ''${colours[bilinear]} crt ''${colours[crt]}" >$out/colours
    pkill -x cage || true
  ''
