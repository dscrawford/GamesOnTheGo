# Ryujinx's rows on real Ryujinx: env-switch's launch on our homebrew
# (tests/fixtures/nx-nro, two GPU-cleared halves) under cage, each pick through
# `gotg-killswitch --apply`, read back from Ryujinx's screenshot and seen in
# one taken here, and in what the homebrew and a grim shot of the output say.
{ pkgs, packages }:
let
  env = packages.env-switch;
  cross = pkgs.pkgsCross.aarch64-embedded.buildPackages;
  nro =
    pkgs.runCommand "halves.nro"
      {
        nativeBuildInputs = [
          cross.gcc
          cross.binutils
        ];
      }
      ''
        src=${../../tests/fixtures/nx-nro}
        aarch64-none-elf-gcc -O2 -ffreestanding -nostdlib -fno-builtin -Wall -Werror \
          -Wl,--no-warn-rwx-segments -T $src/nro.ld -o nro.elf $src/start.S $src/main.c
        aarch64-none-elf-objcopy -O binary nro.elf $out
      '';
in
pkgs.runCommand "check-settings-ryujinx"
  {
    nativeBuildInputs = [
      pkgs.cage
      pkgs.grim
      pkgs.imagemagick
      pkgs.jq
      pkgs.xdotool
      pkgs.procps
      pkgs.util-linux
      packages.gotg-killswitch
    ];
  }
  ''
    fail() {
      echo "FAIL: $*" >&2
      grep -av "Warning\\|keysym\\|^>\\|^   at " launch.log | tail -40 >&2
      exit 1
    }
    trap 'fail "stopped at line $LINENO"' ERR
    export HOME=$TMPDIR GOTG_ENV_STATE=$TMPDIR/state
    mkdir -p $out
    table=${env}/share/gotg/settings.json
    ryujinx=$GOTG_ENV_STATE/config/Ryujinx
    shots=$ryujinx/screenshots

    # A homebrew needs no keys, but Ryujinx refuses to start without the file
    # (Program.cs). Its config is written blind, as the launch does on a first
    # run, then edited: Vulkan, which it picks only where it finds a GPU, for
    # lavapipe's; and its memory in a page table, as the others map guest
    # memory from /dev/shm, 64 MiB in a build sandbox, and the game faults on
    # its first heap. No row reads either.
    mkdir -p "$ryujinx/system" "$shots"
    touch "$ryujinx/system/prod.keys"
    env -u DISPLAY -u WAYLAND_DISPLAY XDG_CONFIG_HOME=$GOTG_ENV_STATE/config \
      ${pkgs.callPackage ../../pkgs/ryubing { }}/bin/Ryujinx >/dev/null 2>&1 || true
    [ -f "$ryujinx/Config.json" ] || fail "Ryujinx wrote no config"
    jq '.graphics_backend = "Vulkan" | .memory_manager_mode = "SoftwarePageTable"' "$ryujinx/Config.json" >config.json
    mv config.json "$ryujinx/Config.json"
    # Ryujinx opens a homebrew for writing too (ProcessLoader.LoadNxo).
    install -m 644 ${nro} halves.nro

    launch() {
      # A runtime directory each, so each cage is wayland-0.
      export XDG_RUNTIME_DIR=$TMPDIR/run$1
      mkdir -m 700 -p "$XDG_RUNTIME_DIR"
      : >launch.log
      GOTG_VK_DRIVER_FILES=${pkgs.mesa}/share/vulkan/icd.d/lvp_icd.x86_64.json \
        WLR_BACKENDS=headless WLR_RENDERER=pixman WLR_LIBINPUT_NO_DEVICES=1 \
        WLR_HEADLESS_OUTPUTS=1 GOTG_FULLSCREEN=0 \
        setsid cage -- ${env}/bin/gotg-play $PWD/halves.nro >launch.log 2>&1 &
      cage=$!
      for _ in $(seq 60); do
        DISPLAY=$(grep -ao 'Xwayland on :[0-9]*' launch.log | grep -o ':[0-9]*') && break
        sleep 1
      done
      [ -n "$DISPLAY" ] || fail "no Xwayland"
      export DISPLAY WAYLAND_DISPLAY=wayland-0
      # Its frames, every 120 (main.c).
      for _ in $(seq 180); do
        grep -aq 'gotg-nro: frame' launch.log && return
        grep -aq 'gotg-nro: failed' launch.log && fail "the homebrew failed"
        kill -0 $cage 2>/dev/null || fail "the launch ended before the homebrew ran"
        sleep 1
      done
      fail "the homebrew drew nothing in 180 s"
    }
    stop() {
      kill $cage
      wait $cage || true
      # Ryujinx writes its config as it goes; the next launch edits it.
      for _ in $(seq 30); do
        pgrep -x Ryujinx >/dev/null || return 0
        sleep 1
      done
      fail "Ryujinx outlived its cage"
    }
    # The frame size the homebrew was told (am GetDefaultDisplayResolution).
    drawn() {
      local said
      said=$(grep -ao 'gotg-nro: drawing [0-9a-f]*' launch.log | tail -1 | grep -o '[0-9a-f]*$')
      echo "$1: the homebrew draws $((16#''${said:0:8}))x$((16#''${said:8:8}))" | tee -a $out/frames.txt
      [ "$((16#''${said:0:8}))x$((16#''${said:8:8}))" = "$2" ] || fail "$1: not $2"
    }
    pick() {
      local said
      said=$(gotg-killswitch --apply "$table" "$1") || fail "apply $1: $said"
      echo "$said" | tee -a $out/picks.txt
      case "$said" in
        "$1 now=$2"*) ;;
        *) fail "read-back for $1: $said" ;;
      esac
    }
    # Ryujinx's screenshot taken here, its size and both halves' colours: the
    # rendered frame, scaled, the homebrew's orange left and blue right.
    shot() {
      local new size
      for _ in 1 2 3; do
        xdotool keydown F8
        sleep 0.1
        xdotool keyup F8
        for _ in $(seq 20); do
          new=$(find "$shots" -name '*.png' 2>/dev/null | head -1)
          [ -n "$new" ] && sleep 1 && break
          sleep 1
        done
        [ -n "$new" ] && break
      done
      [ -n "$new" ] || fail "$1: no screenshot"
      mv "$new" "$out/$1.png"
      size=$(magick identify -format '%wx%h' "$out/$1.png")
      echo "$1: screenshot $size" | tee -a $out/frames.txt
      [ "$size" = "$2" ] || fail "$1: the screenshot is $size, not $2"
      magick "$out/$1.png" -format '%[fx:int(255*p{w/4,h/2}.r)] %[fx:int(255*p{w/4,h/2}.b)] %[fx:int(255*p{3*w/4,h/2}.r)] %[fx:int(255*p{3*w/4,h/2}.b)]' info: |
        awk '{ exit !($1 > 200 && $2 < 80 && $3 < 80 && $4 > 160) }' ||
        fail "$1: the halves are not orange and blue"
    }
    # The width over the height of the picture on the output, from its middle
    # row and its left half's middle column: the aspect it is presented at.
    aspect() {
      local size w h x=""
      # The first frames can reach the output a moment after the log says so.
      for _ in $(seq 10); do
        grim "$out/$1-output.png" || fail "no grim shot for $1"
        size=$(magick identify -format '%w %h' "$out/$1-output.png")
        x=$(magick "$out/$1-output.png" -crop "''${size% *}x1+0+$((''${size#* } / 2))" -depth 8 txt:- |
          sed -n 's/^\([0-9]*\),[0-9]*: (\([0-9]*\),[0-9]*,\([0-9]*\).*/\1 \2 \3/p' |
          awk '!x && $2 > 180 && $3 < 100 { x = $1 + 10 } END { print x }')
        [ "$x" = "" ] || break
        sleep 1
      done
      [ "$x" != "" ] || fail "$1: no picture on the output"
      w=$(magick "$out/$1-output.png" -crop "''${size% *}x1+0+$((''${size#* } / 2))" -depth 8 txt:- | count)
      h=$(magick "$out/$1-output.png" -crop "1x''${size#* }+$x+0" -depth 8 txt:- | count)
      echo "$1: the picture is $w x $h on the output" | tee -a $out/frames.txt >&2
      echo $((w * 100 / h))
    }
    count() {
      sed -n 's/^[0-9]*,[0-9]*: (\([0-9]*\),[0-9]*,\([0-9]*\).*/\1 \2/p' |
        awk '($1 > 180 && $2 < 100) || ($1 < 100 && $2 > 160) { n++ } END { print n + 0 }'
    }

    # Docked, Ryujinx's default: a 1080p frame, at each scale.
    launch 1
    drawn docked 1920x1080
    shot docked-1 1920x1080
    wide=$(aspect docked)
    [ "$wide" -ge 172 ] && [ "$wide" -le 183 ] || fail "16:9 is presented at $wide/100"
    pick video.res_scale=2 2
    shot docked-2 3840x2160

    # Kept for the next launch, not applied to this one.
    pick video.docked=handheld set
    pick video.aspect=4x3 set
    [ "$(cat "$GOTG_ENV_STATE/settings/video.docked")" = handheld ] || fail "the mode was not kept"
    drawn still-docked 1920x1080
    stop

    # Handheld at 4:3: a 720p frame, at every scale round the ring.
    launch 2
    drawn handheld 1280x720
    narrow=$(aspect handheld)
    [ "$narrow" -ge 128 ] && [ "$narrow" -le 139 ] || fail "4:3 is presented at $narrow/100"
    pick video.res_scale=2 2
    shot handheld-2 2560x1440
    pick video.res_scale=3 3
    shot handheld-3 3840x2160
    pick video.res_scale=4 4
    shot handheld-4 5120x2880
    pick video.res_scale=1 1
    shot handheld-1 1280x720

    pick video.docked=docked set
    pick video.aspect=16x9 set
    stop
    launch 3
    drawn docked-again 1920x1080
    stop
  ''
