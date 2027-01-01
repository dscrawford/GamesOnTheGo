# GTA VI on PengVIn: what its preLaunch hands `pengvin run` -- our patched RADV
# off NVIDIA, the dump's executable folder, setup's files linked from the
# store -- and larp's save set, as Darner plays it. No PengVIn is built.
{ pkgs }:
let
  fake = pkgs.runCommand "fake-pengvin" { } ''
    mkdir -p $out/deps/fsr4 $out/deps/rr $out/radv
    touch $out/deps/fsr4/amd_fidelityfx_upscaler_vk.dll $out/deps/rr/libpengvin_rr.so
  '';
  game = import ../../src/client/env/games/xboxseries/world.grand_theft_auto_vi.pengvin.nix {
    base = { };
    inherit pkgs;
    gotgPkgs.pengvin = fake // {
      radv = "${fake}/radv";
      deps = "${fake}/deps";
    };
  };
  launch = pkgs.writeText "pengvin-prelaunch.sh" game.preLaunch;
  icd = "${fake}/radv/share/vulkan/icd.d/radeon_icd.x86_64.json";
in
pkgs.runCommand "check-pengvin-prelaunch" { } ''
  set -u
  export PATH=${pkgs.coreutils}/bin:${pkgs.findutils}/bin:${pkgs.gnugrep}/bin
  fail() { echo "FAIL: $*" >&2; exit 1; }
  export state=$TMPDIR/state saves_state=$TMPDIR/larp target=$TMPDIR/dump
  unset GOTG_GPU_VENDOR
  # A dump as the catalog places it: the executable one folder down.
  mkdir -p $target/game && touch $target/game/game_scarlett_master.exe
  card() { export GOTG_DRM_DIR=$TMPDIR/drm-$1; mkdir -p $GOTG_DRM_DIR/card0/device; echo "$2" >$GOTG_DRM_DIR/card0/device/vendor; }
  # The arguments the preLaunch leaves before the launcher's own, one per line.
  seen() {
    ${pkgs.bash}/bin/bash -euo pipefail -c 's=$1; shift; . "$s" 2>"$TMPDIR/log"; printf "%s\n" "$@"' \
      _ ${launch} --extra || fail "the preLaunch failed: $(cat $TMPDIR/log)"
  }
  driver='driver.vulkan={ icd = "${icd}", family = "radv" }'

  card amd 0x1002
  got=$(seen)
  want=$(printf '%s\n' --game $target/game --set "$driver" --extra)
  [ "$got" = "$want" ] || fail "AMD: wanted $want, got $got"
  grep -q "pengvin: graphics card amd" $TMPDIR/log || fail "log: $(cat $TMPDIR/log)"
  # Setup's files, each a link into the store, in folders it can still write.
  [ "$(readlink $state/pengvin/deps/rr/libpengvin_rr.so)" = ${fake}/deps/rr/libpengvin_rr.so ] || fail "rr not linked"
  [ -L $state/pengvin/deps/fsr4/amd_fidelityfx_upscaler_vk.dll ] || fail "fsr4 not linked"
  [ ! -L $state/pengvin/deps/fsr4 ] || fail "deps/fsr4 is a link, so setup cannot write there"
  [ -f $state/pengvin/config.toml ] || fail "no config.toml for --config"
  # larp's saves, shared.
  for d in saves storage; do
    [ "$(readlink $state/pengvin/saves/7952987A/$d)" = $saves_state/larp/data/7952987A/$d ] || fail "$d not larp's"
  done

  # NVIDIA: PengVIn's own choice of driver.
  card nvidia 0x10de
  [ "$(seen)" = "$(printf '%s\n' --game $target/game --extra)" ] || fail "NVIDIA: $(seen)"
  # No card the kernel names (a container): ours all the same.
  export GOTG_DRM_DIR=$TMPDIR/none
  seen | grep -qxF "$driver" || fail "unknown card: $(seen)"
  GOTG_GPU_VENDOR=nvidia seen | grep -qxF "$driver" && fail "GOTG_GPU_VENDOR=nvidia still names our RADV"

  # The executable at the top of the dump.
  rm -r $target/game && touch $target/game_scarlett_master.exe
  seen | head -n 2 | tail -n 1 | grep -qx "$target" || fail "top-level exe: $(seen)"

  # A real folder where the link to larp's saves belongs: stop, not split the set.
  rm $state/pengvin/saves/7952987A/saves && mkdir $state/pengvin/saves/7952987A/saves
  if ${pkgs.bash}/bin/bash -euo pipefail -c '. "$1"' _ ${launch} 2>$TMPDIR/log; then
    fail "a split-off save folder was taken"
  fi
  grep -q "is a folder, not the link" $TMPDIR/log || fail "log: $(cat $TMPDIR/log)"

  # The run's settings: GOTG's paths and pads awake without focus.
  ${
    let
      args = pkgs.lib.concatStringsSep "\n" game.args;
    in
    ''
      for want in 'paths.saves="{state}/pengvin/saves"' 'paths.deps="{state}/pengvin/deps"' input.background_gamepad=true; do
        printf '%s\n' ${pkgs.lib.escapeShellArg args} | grep -qxF "$want" || fail "args lack $want"
      done
    ''
  }
  touch $out
''
