# PCSX2's Video rows on real PCSX2: env-ps2's launch on a GS dump of ours
# (tests/fixtures/gs-dump), which PCSX2 replays with no BIOS, under cage. Each
# pick is `gotg-killswitch --apply`, read back from PCSX2's log, and seen in
# cage's frame (aspect) and PCSX2's own screenshot (internal resolution).
{ pkgs, packages }:
let
  env = packages.env-ps2;
  dump = pkgs.runCommand "halves.gs" { nativeBuildInputs = [ pkgs.python3 ]; } ''
    python3 -I ${../../tests/fixtures/gs-dump/gsdump.py} $out
  '';
  memfd = pkgs.runCommandCC "memfd-shm.so" { } ''
    $CC -shared -fPIC -O2 -Wall -Werror -o $out ${../../tests/fixtures/gx-dol/memfd-shm.c}
  '';
in
pkgs.runCommand "check-settings-pcsx2"
  {
    nativeBuildInputs = [
      pkgs.cage
      pkgs.grim
      pkgs.imagemagick
      pkgs.xdotool
      pkgs.procps
      pkgs.util-linux
      packages.gotg-killswitch
    ];
  }
  ''
    export HOME=$TMPDIR XDG_RUNTIME_DIR=$TMPDIR/run GOTG_ENV_STATE=$TMPDIR/state
    mkdir -m 700 -p "$XDG_RUNTIME_DIR" $out
    table=${env}/share/gotg/settings.json
    pcsx2=$GOTG_ENV_STATE/config/PCSX2
    log=$pcsx2/logs/emulog.txt
    fail() {
      echo "FAIL: $*" >&2
      grep -v "Warning\\|keysym\\|^>" launch.log | tail -30 >&2
      tail -40 "$log" >&2
      exit 1
    }

    # Vulkan, so upscaling is PCSX2's to do; screenshots at the internal
    # resolution; and no sound server, whose error is a modal dialog.
    mkdir -p "$pcsx2/inis"
    printf '%s\n' "[EmuCore/GS]" "Renderer = 14" "ScreenshotSize = 1" \
      "[SPU2/Output]" "Backend = Null" >"$pcsx2/inis/PCSX2.ini"

    GOTG_VK_DRIVER_FILES=${pkgs.mesa}/share/vulkan/icd.d/lvp_icd.x86_64.json \
      LD_PRELOAD=${memfd} \
      WLR_BACKENDS=headless WLR_RENDERER=pixman WLR_LIBINPUT_NO_DEVICES=1 \
      WLR_HEADLESS_OUTPUTS=1 GOTG_FULLSCREEN=1 \
      setsid cage -- ${env}/bin/gotg-play ${dump} >launch.log 2>&1 &
    launch=$!
    for _ in $(seq 60); do
      DISPLAY=$(grep -o 'Xwayland on :[0-9]*' launch.log | grep -o ':[0-9]*') && break
      sleep 1
    done
    [ -n "$DISPLAY" ] || fail "no Xwayland"
    export DISPLAY WAYLAND_DISPLAY=wayland-0
    for _ in $(seq 300); do
      grep -q "VM subsystems initialized" "$log" 2>/dev/null && break
      kill -0 $launch 2>/dev/null || fail "the launch ended before PCSX2 ran"
      sleep 1
    done
    grep -q "VM subsystems initialized" "$log" || fail "PCSX2 did not start the dump in 300 s"

    # Cage's frame: the picture's width along the middle row, and its halves.
    frame() {
      local size row
      grim "$out/$1.png" || fail "no frame for $1"
      size=$(magick identify -format '%w %h' "$out/$1.png")
      row="-crop ''${size% *}x1+0+$((''${size#* } / 2)) +repage -bordercolor black -border 1 -fuzz 10% -trim"
      # shellcheck disable=SC2086
      echo "''${size#* } $(magick "$out/$1.png" $row -format '%w %[pixel:p{w/4,0}] %[pixel:p{3*w/4,0}]' info:)"
    }
    # PCSX2's own screenshot (F12), pressed again while none comes: the first
    # key XTEST sends a Qt window is dropped.
    shot() {
      local before
      before=$(grep -c "Saved screenshot" "$log")
      rm -f "$pcsx2"/snaps/*.png
      for n in $(seq 60); do
        [ $((n % 10)) = 1 ] && xdotool key F12
        [ "$(grep -c "Saved screenshot" "$log")" -gt "$before" ] && break
        sleep 0.5
      done
      [ "$(grep -c "Saved screenshot" "$log")" -gt "$before" ] || return 1
      mv "$pcsx2"/snaps/*.png "$out/$1.png"
      magick identify -format '%w %h' "$out/$1.png"
    }
    look() {
      local seen h w halves size want
      seen=$(frame "$1")
      echo "$1: frame $seen" | tee -a $out/frames.txt
      read -r h w halves <<<"$seen"
      [ "$halves" = "srgb(240,144,32) srgb(32,96,208)" ] || fail "$1 lost the dump's halves: $seen"
      want=$((h * 4 / 3))
      [ "$3" = wide ] && want=$((h * 16 / 9))
      [ $((w - want)) -le 2 ] && [ $((want - w)) -le 2 ] || fail "$1 is $w wide in $h, not $3"
      size=$(shot "$1-internal") || fail "no screenshot for $1"
      echo "$1: screenshot $size" | tee -a $out/frames.txt
      [ "$size" = "$((640 * $2)) $((480 * $2))" ] || fail "$1's screenshot is $size, not $2x"
    }
    pick() {
      local said
      said=$(gotg-killswitch --apply "$table" "$1") || fail "apply $1: $said"
      echo "$said" | tee -a $out/picks.txt
      case "$said" in
        "$1 now=''${1#*=} "*) ;;
        *) fail "read-back for $1: $said" ;;
      esac
      sleep 2
    }

    for _ in $(seq 60); do
      case "$(frame wait)" in *"srgb(240,144,32) srgb(32,96,208)") break ;; esac
      sleep 2
    done
    look start 1 standard
    pick video.resolution=2
    look res-2 2 standard
    pick video.aspect=16:9
    look wide-2 2 wide
    pick video.resolution=4
    look wide-4 4 wide
    pick video.aspect=4:3
    look standard-4 4 standard
    pick video.resolution=1
    look standard-1 1 standard
    pick video.aspect=auto
    look auto-1 1 standard
    if gotg-killswitch --apply "$table" video.aspect=21:9; then fail "21:9 was taken"; fi
    rm -f $out/wait.png
    kill -- -$launch 2>/dev/null || true
  ''
