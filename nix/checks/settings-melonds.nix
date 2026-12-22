# melonDS's live rows on real melonDS: env-nds's launch on our homebrew
# (tests/fixtures/nds-halves) under cage, each pick through `gotg-killswitch
# --apply`, read back where melonDS says, and seen in a grim shot of the output.
{ pkgs, packages }:
let
  env = packages.env-nds;
  binutils = pkgs.pkgsCross.arm-embedded.buildPackages.binutils;
  rom =
    pkgs.runCommand "halves.nds"
      {
        nativeBuildInputs = [
          binutils
          pkgs.python3
        ];
      }
      ''
        src=${../../tests/fixtures/nds-halves}
        arm-none-eabi-as -o arm9.o $src/arm9.s
        arm-none-eabi-objcopy -O binary arm9.o arm9.bin
        python3 -I $src/nds.py arm9.bin $out
      '';
in
pkgs.runCommand "check-settings-melonds"
  {
    nativeBuildInputs = [
      pkgs.cage
      pkgs.grim
      pkgs.imagemagick
      pkgs.xorg.xprop
      pkgs.procps
      pkgs.util-linux
      packages.gotg-killswitch
    ];
  }
  ''
    fail() {
      echo "FAIL: $*" >&2
      grep -v "Warning\\|keysym\\|^>\\|ALSA" launch.log | tail -30 >&2
      exit 1
    }
    export HOME=$TMPDIR GOTG_ENV_STATE=$TMPDIR/state
    mkdir -p $out
    table=${env}/share/gotg/settings.json

    launch() {
      # A runtime directory each, so each cage is wayland-0.
      export XDG_RUNTIME_DIR=$TMPDIR/run$1
      mkdir -m 700 -p "$XDG_RUNTIME_DIR"
      : >launch.log
      WLR_BACKENDS=headless WLR_RENDERER=pixman WLR_LIBINPUT_NO_DEVICES=1 \
        WLR_HEADLESS_OUTPUTS=1 \
        setsid cage -- ${env}/bin/gotg-play ${rom} >launch.log 2>&1 &
      cage=$!
      for _ in $(seq 60); do
        DISPLAY=$(grep -o 'Xwayland on :[0-9]*' launch.log | grep -o ':[0-9]*') && break
        sleep 1
      done
      [ -n "$DISPLAY" ] || fail "no Xwayland"
      export DISPLAY WAYLAND_DISPLAY=wayland-0
      for _ in $(seq 120); do
        title | grep -q '^\[[0-9]*/[0-9]*\]' && return
        kill -0 $cage 2>/dev/null || fail "the launch ended before melonDS ran"
        sleep 1
      done
      fail "melonDS said no speed in 120 s: $(title)"
    }
    title() {
      local w
      for w in $(xprop -root _NET_CLIENT_LIST 2>/dev/null | grep -o '0x[0-9a-f]*'); do
        xprop -id "$w" WM_CLASS | grep -q melonDS || continue
        xprop -id "$w" _NET_WM_NAME | sed -n 's/.* = "\(.*\)"/\1/p'
      done
    }

    # Across the output's middle row: the screen on the left (red, engine A's
    # top screen, or blue), and where on the red screen its darker left part
    # ends, in DS pixels.
    look() {
      local size
      grim "$out/$1.png" || fail "no shot for $1"
      size=$(magick identify -format '%w %h' "$out/$1.png")
      magick "$out/$1.png" -crop "''${size% *}x1+0+$((''${size#* } / 2))" -depth 8 txt:- |
        sed -n 's/^\([0-9]*\),[0-9]*: (\([0-9]*\),\([0-9]*\),\([0-9]*\).*/\1 \2 \3 \4/p' |
        awk '
          r + g + b == 0 && $2 + $3 + $4 > 60 { r = $2; g = $3; b = $4 }
          $2 > 90 && $3 < 40 && $4 < 40 { if (!start) start = $1; width++; if ($2 > 200 && !edge) edge = $1 }
          END {
            if (!width) { print "none"; exit }
            if (!edge) edge = start + width
            printf "%s %d\n", (r > b ? "red" : "blue"), int((edge - start) * 256 / width + 0.5)
          }'
    }
    left() {
      local said
      said=$(look "$1")
      echo "$1: left $said" | tee -a $out/frames.txt
      [ "''${said%% *}" = "$2" ] || fail "$1: the left screen is ''${said%% *}, not $2"
    }
    # Frames a second, from how far the homebrew's edge moves (a pixel every
    # 16 frames, 256 round) over four seconds of the clock.
    rate() {
      local a b t0 t1
      t0=$(date +%s%N)
      a=$(look "$1-a")
      sleep 4
      t1=$(date +%s%N)
      b=$(look "$1-b")
      echo $(( ((''${b#* } - ''${a#* } + 256) % 256) * 16 * 1000000000 / (t1 - t0) ))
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

    launch 1
    left start red
    normal=$(rate normal)
    echo "normal: $normal fps, title $(title)" | tee -a $out/frames.txt
    [ "$normal" -ge 45 ] && [ "$normal" -le 75 ] || fail "the homebrew ran at $normal fps"

    pick video.swap=on set
    left swapped blue
    [ "$(cat $GOTG_ENV_STATE/settings/video.swap)" = on ] || fail "the swap was not kept"
    pick video.swap=off set
    left unswapped red
    pick video.swap=on set
    left swapped-again blue

    pick emulator.speed=fast fast
    fast=$(rate fast)
    echo "fast: $fast fps, title $(title)" | tee -a $out/frames.txt
    [ $((fast * 4)) -gt $((normal * 5)) ] || fail "fast-forward ran at $fast fps, normal $normal"
    pick emulator.speed=fast fast
    pick emulator.speed=normal normal
    again=$(rate normal-again)
    echo "normal again: $again fps, title $(title)" | tee -a $out/frames.txt
    [ "$again" -ge 45 ] && [ "$again" -le 75 ] || fail "back to normal ran at $again fps"

    # The next launch starts where the overlay left the swap.
    kill $cage
    wait $cage || true
    launch 2
    left relaunched blue
    pick video.swap=off set
    left relaunched-unswapped red
    kill $cage
  ''
