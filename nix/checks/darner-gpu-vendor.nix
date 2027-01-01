# GTA VI on Darner by graphics card: DLSS and Reflex on NVIDIA; FSR and no
# Reflex elsewhere; GE on both; Darner's own video memory limit everywhere.
{ pkgs }:
let
  game = import ../../src/client/env/games/xboxseries/world.grand_theft_auto_vi.darner.nix {
    base.env.PROTONPATH = "/nonexistent/ge";
    gotgPkgs = { };
    helpers = { };
  };
  launch = pkgs.writeText "darner-prelaunch.sh" game.preLaunch;
in
pkgs.runCommand "check-darner-gpu-vendor" { } ''
  set -u
  export PATH=${pkgs.coreutils}/bin:${pkgs.gnugrep}/bin
  fail() { echo "FAIL: $*" >&2; exit 1; }
  export DARNER_DATA_DIR=$TMPDIR/darner/data saves_state=$TMPDIR/saves
  export PROTONPATH=/nonexistent/ge
  unset DARNER_UPSCALER DARNER_REFLEX DARNER_CARD_BUDGET_MB GOTG_PROTON GOTG_GPU_VENDOR

  # A Steam with Proton Experimental, which only GOTG_PROTON picks.
  export HOME=$TMPDIR/home
  exp="$HOME/.local/share/Steam/steamapps/common/Proton - Experimental"
  mkdir -p "$exp" && touch "$exp/proton"
  # An nvidia-smi that records being asked: nothing should ask it (#553's
  # limit filled the card anyway, so Darner's Auto is back).
  smi=$TMPDIR/nvidia-smi
  printf '#!${pkgs.bash}/bin/bash\ntouch %s/asked\necho 9400\n' "$TMPDIR" >$smi && chmod +x $smi
  export GOTG_NVIDIA_SMI=$smi

  # A fake /sys/class/drm: card <n> <vendor> [vram total MiB, used MiB].
  card() {
    local d=$GOTG_DRM_DIR/card$1/device
    mkdir -p $d && echo "$2" >$d/vendor
    if [ $# -gt 2 ]; then
      echo $(($3 * 1048576)) >$d/mem_info_vram_total
      echo $(($4 * 1048576)) >$d/mem_info_vram_used
    fi
  }
  machine() { export GOTG_DRM_DIR=$TMPDIR/drm-$1; rm -rf $GOTG_DRM_DIR; mkdir -p $GOTG_DRM_DIR; }
  # The upscaler, Reflex, Proton and limit a launch would start Darner with.
  seen() {
    ${pkgs.bash}/bin/bash -euo pipefail -c '. "$1" 2>"$TMPDIR/log"
      printf "%s %s %s %s" "$DARNER_UPSCALER" "''${DARNER_REFLEX-unset}" "$PROTONPATH" "''${DARNER_CARD_BUDGET_MB-unset}"' \
      _ ${launch} || fail "the preLaunch failed: $(cat $TMPDIR/log)"
  }
  expect() { # want what
    got=$(seen)
    [ "$got" = "$1" ] || fail "$2: wanted '$1', got '$got'"
  }

  # The owner's: an RTX card beside a Ryzen's iGPU.
  machine nvidia; card 0 0x1002 512 100; card 1 0x10de
  expect "dlss boost /nonexistent/ge unset" "NVIDIA beside an AMD iGPU"
  grep -q "darner: graphics card nvidia" $TMPDIR/log || fail "log: $(cat $TMPDIR/log)"

  # The second player's: an RX 9070 XT (16 GiB), 2 GiB in use.
  machine amd; card 0 0x1002 16304 2048
  expect "fsr unset /nonexistent/ge unset" "RX 9070 XT"
  grep -q "darner: graphics card amd" $TMPDIR/log || fail "log: $(cat $TMPDIR/log)"
  # Beside an Intel iGPU and an AMD iGPU.
  machine amd2; card 0 0x8086; card 1 0x1002 512 300; card 2 0x1002 16304 2048
  expect "fsr unset /nonexistent/ge unset" "RX 9070 XT beside iGPUs"
  # Intel alone: FSR and GE.
  machine intel; card 0 0x8086
  expect "fsr unset /nonexistent/ge unset" "Intel"
  # No card the kernel names: as NVIDIA (DLSS, Reflex).
  machine none
  expect "dlss boost /nonexistent/ge unset" "no DRM cards"
  [ ! -e $TMPDIR/asked ] || fail "nvidia-smi was asked"

  # The player's own values win over every default, and a limit of their
  # own reaches Darner as they set it.
  machine amd; card 0 0x1002 16304 2048
  got=$(DARNER_UPSCALER=dlss DARNER_REFLEX=on GOTG_PROTON=experimental DARNER_CARD_BUDGET_MB=4096 seen)
  [ "$got" = "dlss on $exp 4096" ] || fail "overrides on AMD: $got"
  machine nvidia; card 0 0x10de
  got=$(DARNER_CARD_BUDGET_MB=7168 seen)
  [ "$got" = "dlss boost /nonexistent/ge 7168" ] || fail "own limit on NVIDIA: $got"
  got=$(GOTG_GPU_VENDOR=nvidia seen)
  [ "$got" = "dlss boost /nonexistent/ge unset" ] || fail "GOTG_GPU_VENDOR=nvidia: $got"
  touch $out
''
