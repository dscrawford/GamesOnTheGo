# GTA VI on Darner: a video memory limit a GB under the card's free room,
# one of Darner's own menu values; the player's own value wins.
{ pkgs }:
let
  game = import ../../src/client/env/games/xboxseries/world.grand_theft_auto_vi.darner.nix {
    base.env.PROTONPATH = "/nonexistent/proton";
    gotgPkgs = { };
    helpers = { };
  };
  launch = pkgs.writeText "darner-prelaunch.sh" game.preLaunch;
in
pkgs.runCommand "check-darner-card-budget" { } ''
  set -u
  export PATH=${pkgs.coreutils}/bin
  export DARNER_DATA_DIR=$TMPDIR/darner/data saves_state=$TMPDIR/saves
  export PROTONPATH=/nonexistent/proton HOME=$TMPDIR/home GOTG_DRM_DIR=$TMPDIR/no-drm
  fail() { echo "FAIL: $*" >&2; exit 1; }
  # A stand-in nvidia-smi answering with $FREE (one line per card), and
  # recording that it was asked.
  smi=$TMPDIR/nvidia-smi
  cat >$smi <<'EOF'
  #!${pkgs.bash}/bin/bash
  touch "$TMPDIR/asked"
  [ -n "''${FREE:-}" ] || exit 9
  printf '%b\n' "$FREE"
  EOF
  chmod +x $smi
  export GOTG_NVIDIA_SMI=$smi
  # What the game would be started with: the limit, or "unset".
  seen() {
    ${pkgs.bash}/bin/bash -euo pipefail -c \
      '. "$1"; printf "%s" "''${DARNER_CARD_BUDGET_MB-unset}"' _ ${launch} \
      || fail "the preLaunch failed (FREE=''${FREE:-})"
  }
  expect() { # FREE want
    got=$(FREE="$1" seen)
    [ "$got" = "$2" ] || fail "free $1 MB: wanted $2, got $got"
  }

  unset DARNER_CARD_BUDGET_MB
  # The owner's card, 2026-12-31: a budget of 9300-9418 MB filled and stalled.
  expect 9400 8192
  expect 9216 8192
  expect 10240 9216
  expect 12000 10240
  expect 23000 20480
  expect 30000 22528
  # On the menu's steps alone, the line between two.
  expect 6143 4096
  expect 6144 5120
  # Two cards: the larger room.
  expect '3000\n9400' 8192
  # Too small for the smallest step, no NVIDIA card, or no number: Darner's Auto.
  expect 5000 unset
  expect "" unset
  expect '[N/A]' unset
  GOTG_NVIDIA_SMI=/nonexistent/nvidia-smi
  expect 9400 unset
  GOTG_NVIDIA_SMI=$smi

  # The player's own value wins, and the card is not asked.
  rm -f $TMPDIR/asked
  got=$(DARNER_CARD_BUDGET_MB=6144 FREE=9400 seen)
  [ "$got" = 6144 ] || fail "override: $got"
  [ ! -e $TMPDIR/asked ] || fail "nvidia-smi was asked with a limit set"

  # The controls defaults (#541) are still there beside it.
  got=$(FREE=9400 ${pkgs.bash}/bin/bash -euo pipefail -c '. "$1"; printf "%s %s" "$DARNER_PC_CONTROLS" "$DARNER_MNK"' _ ${launch})
  [ "$got" = "darner 0" ] || fail "controls defaults: $got"
  touch $out
''
