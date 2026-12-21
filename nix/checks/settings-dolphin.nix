# Dolphin's Video rows on real Dolphin: env-gamecube's launch on our homebrew
# (tests/fixtures/gx-dol) under cage, each pick through `gotg-killswitch
# --apply` and read back from Dolphin's screenshot, kept here.
{ pkgs, packages }:
let
  env = packages.env-gamecube;
  cc = pkgs.pkgsCross.ppc-embedded.buildPackages.gcc;
  dol =
    pkgs.runCommand "gx.dol"
      {
        nativeBuildInputs = [
          cc
          pkgs.python3
        ];
      }
      ''
        src=${../../tests/fixtures/gx-dol}
        powerpc-none-eabi-gcc -mcpu=750 -O2 -ffreestanding -fno-builtin -nostdlib \
          -msdata=none -G 0 -Wall -Werror -T $src/dol.ld -o gx.elf $src/gx.c
        powerpc-none-eabi-objcopy -O binary gx.elf gx.bin
        python3 -I $src/dol.py gx.bin $out
      '';
  memfd = pkgs.runCommandCC "memfd-shm.so" { } ''
    $CC -shared -fPIC -O2 -Wall -Werror -o $out ${../../tests/fixtures/gx-dol/memfd-shm.c}
  '';
in
pkgs.runCommand "check-settings-dolphin"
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
      echo "Dolphin's log:" >&2
      grep -av "Available extension\\|ShaderCache" "$data/Logs/dolphin.log" | tail -40 >&2
      find "$data/ScreenShots" -ls >&2
      exit 1
    }
    export HOME=$TMPDIR XDG_RUNTIME_DIR=$TMPDIR/run GOTG_ENV_STATE=$TMPDIR/state
    mkdir -m 700 -p "$XDG_RUNTIME_DIR" $out
    table=${env}/share/gotg/settings.json
    data=$GOTG_ENV_STATE/data/dolphin-emu

    # Dolphin's log, for a run with no frame to say why.
    mkdir -p "$GOTG_ENV_STATE/config/dolphin-emu"
    printf '%s\n' "[Options]" "Verbosity = 4" "WriteToFile = True" "[Logs]" \
      "BOOT = True" "CORE = True" "VIDEO = True" "MEMMAP = True" "CONTROLLERINTERFACE = True" \
      >"$GOTG_ENV_STATE/config/dolphin-emu/Logger.ini"

    # No GPU: the launch's own path to GL on a machine without one
    # (foreign-gl.nix), pointed at lavapipe, Dolphin's Vulkan backend there.
    touch started
    GOTG_VK_DRIVER_FILES=${pkgs.mesa}/share/vulkan/icd.d/lvp_icd.x86_64.json \
      LD_PRELOAD=${memfd} \
      WLR_BACKENDS=headless WLR_RENDERER=pixman WLR_LIBINPUT_NO_DEVICES=1 \
      WLR_HEADLESS_OUTPUTS=1 GOTG_FULLSCREEN=0 \
      setsid cage -- ${env}/bin/gotg-play ${dol} >launch.log 2>&1 &
    launch=$!
    for _ in $(seq 120); do
      [ -d "$data/ScreenShots" ] && break
      kill -0 $launch 2>/dev/null || fail "the launch ended before Dolphin started"
      sleep 1
    done
    [ -d "$data/ScreenShots" ] || fail "Dolphin did not start in 120 s"

    # Dolphin's own screenshot, through the same FIFO: "WxH left right".
    shot() {
      local before
      before=$(find "$data/ScreenShots" -name '*.png' | wc -l)
      # Pressed again while none comes: a busy Dolphin can miss a press.
      for n in $(seq 40); do
        if [ $((n % 10)) = 1 ]; then
          # A FIFO with no reader yet blocks its writer.
          timeout 5 sh -c 'printf "PRESS Y\n" >"$1"; sleep 0.1; printf "RELEASE Y\n" >"$1"' \
            sh "$data/Pipes/gotg" || true
        fi
        [ "$(find "$data/ScreenShots" -name '*.png' | wc -l)" -gt "$before" ] && break
        sleep 0.25
      done
      local f size=-1
      f=$(find "$data/ScreenShots" -name '*.png' -newer started -printf '%T@ %p\n' | sort -n | tail -1 | cut -d' ' -f2)
      [ -n "$f" ] || return 1
      # Until Dolphin has written it all: a 4K one takes lavapipe a while.
      while [ "$(stat -c %s "$f")" != "$size" ]; do
        size=$(stat -c %s "$f")
        sleep 1
      done
      mv "$f" "$out/$1.png"
      magick "$out/$1.png" -format '%wx%h %[pixel:p{w/4,h/2}] %[pixel:p{3*w/4,h/2}]' info:
    }

    # Until the homebrew draws, for up to about 9 minutes: Dolphin compiles
    # its shaders first, and lavapipe on a shared runner is slow.
    for _ in $(seq 40); do
      kill -0 $launch 2>/dev/null || fail "the launch ended before a frame"
      first=$(shot start) || first="none"
      echo "start: $first"
      case "$first" in
        *"srgb(240,144,32) srgb(32,96,208)") break ;;
      esac
      sleep 3
    done
    case "$first" in
      *"srgb(240,144,32) srgb(32,96,208)") ;;
      *) fail "the homebrew did not draw its halves: $first" ;;
    esac

    pick() {
      local said
      said=$(gotg-killswitch --apply "$table" "$1") || fail "apply $1: $said"
      echo "$said" | tee -a $out/picks.txt
      case "$said" in
        "$1 now=''${1#*=} "*) ;;
        *) fail "read-back for $1: $said" ;;
      esac
    }
    # The homebrew's 640x480 XFB, at the internal resolution N: a 4:3 frame
    # is 640N wide and the start's height times N (Dolphin shapes it to the
    # VI's aspect), a 16:9 one is 480N high and wider than 3:2.
    start_h=''${first#*x}
    start_h=''${start_h%% *}
    look() {
      local measured w h
      measured=$(shot "$1") || fail "no screenshot for $1"
      echo "$1: $measured" | tee -a $out/frames.txt
      w=''${measured%%x*}
      h=''${measured#*x}
      h=''${h%% *}
      case "$measured" in
        *"srgb(240,144,32) srgb(32,96,208)") ;;
        *) fail "$1 lost the homebrew's halves" ;;
      esac
      if [ "$3" = wide ]; then
        [ "$h" -eq $((480 * $2)) ] && [ $((w * 2)) -gt $((h * 3)) ] ||
          fail "$1 is ''${w}x$h, not 16:9 at ''${2}x"
      else
        [ "$w" -eq $((640 * $2)) ] && [ $((h - start_h * $2)) -le "$2" ] &&
          [ $((start_h * $2 - h)) -le "$2" ] ||
          fail "$1 is ''${w}x$h, not 4:3 at ''${2}x"
      fi
    }
    pick video.resolution=2
    look res-2 2 standard
    pick video.aspect=16:9
    look wide-2 2 wide
    pick video.resolution=3
    look wide-3 3 wide
    pick video.aspect=4:3
    look standard-3 3 standard
    pick video.resolution=1
    look standard-1 1 standard
    pick video.aspect=16:9
    look wide-1 1 wide
  ''
