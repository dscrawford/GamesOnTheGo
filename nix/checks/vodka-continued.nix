# GTA VI on Vodka Continued: Series X (series-s the one other), larp's saves linked in, pads
# only, no card budget, and upstream's run.sh handing umu-run the exe's CLI.
# Nothing runs the game; umu-run is a recorder.
{ pkgs, packages }:
let
  inherit (pkgs) lib;
  pkg = packages.vodka-continued;
  env = packages."env-xboxseries-world_grand_theft_auto_vi-vodka-continued";
  ge = pkgs.runCommand "fake-ge" { } ''
    mkdir -p $out && printf '#!/bin/sh\n' >$out/proton && chmod +x $out/proton
  '';
  gotgPkgs = {
    larp = "/nonexistent/larp";
    proton-ge.steamcompattool = "${ge}";
    vodka-continued = pkg;
  };
  base = import ../../src/client/env/xboxseries.nix {
    inherit pkgs gotgPkgs;
    helpers = { };
  };
  game = import ../../src/client/env/games/xboxseries/world.grand_theft_auto_vi.vodka-continued.nix {
    inherit base gotgPkgs;
  };
  seriesS = import ../../src/client/env/games/xboxseries/world.grand_theft_auto_vi.vodka-continued-series-s.nix {
    inherit base gotgPkgs;
  };
  # The launcher's own substitution, for the two placeholders this build uses.
  render = lib.replaceStrings [ "{state}" "{saves}" "{target}" ] [ "$state" "$saves_state" "$target" ];
  exports = lib.concatLines (lib.mapAttrsToList (k: v: "export ${k}=\"${render v}\"") game.env);
  launch = pkgs.writeText "vodka-continued-launch.sh" ''
    ${exports}
    ${game.preLaunch}
    exec ${pkg}/share/vodka-continued/linux/run.sh ${lib.concatMapStringsSep " " (a: "\"${render a}\"") game.args}
  '';
  failures = lib.runTests {
    testSeriesX = {
      expr = game.args;
      expected = [
        "{target}"
        "--"
        "--console"
        "series-x"
      ];
    };
    # Nothing GOTG sets may make it a Series S or cap the card.
    testNoSeriesSNoBudget = {
      expr = lib.filter (
        s: lib.hasInfix "series-s" s || builtins.match ".*(BUDGET|PRETEND_CARD|CONSOLE).*" s != null
      ) (game.args ++ lib.attrNames game.env ++ lib.attrValues game.env);
      expected = [ ];
    };
    testLarpSaves = {
      expr = game.savesOf;
      expected = "env-xboxseries-world_grand_theft_auto_vi-larp";
    };
    testSeriesSIsOnlyItsConsole = {
      expr = {
        args = seriesS.args;
        rest = lib.all (f: seriesS.${f} == game.${f}) [
          "bin"
          "env"
          "preLaunch"
          "savesOf"
        ];
      };
      expected = {
        args = [
          "{target}"
          "--"
          "--console"
          "series-s"
        ];
        rest = true;
      };
    };
  };
in
assert lib.assertMsg (failures == [ ]) "vodka-continued: ${builtins.toJSON failures}";
pkgs.runCommand "check-vodka-continued" { } ''
  set -u
  fail() { echo "FAIL: $*" >&2; exit 1; }
  # The launcher as built carries the same Series X argv.
  grep -q -- "--console series-x" ${env}/bin/* || fail "the built launcher has no --console series-x"
  ! grep -q -- "series-s" ${env}/bin/* || fail "the built launcher names series-s"

  mkdir -p $TMPDIR/bin
  # umu-run records what it was handed; a compiler stand-in passes run.sh's
  # hash check; a builder may lack AVX2, which run.sh checks before anything.
  cat >$TMPDIR/bin/umu-run <<EOF
  #!${pkgs.bash}/bin/bash
  printf '%s\n' "\$@" >$TMPDIR/argv
  env >$TMPDIR/env
  EOF
  cat >$TMPDIR/bin/sha256sum <<EOF
  #!${pkgs.bash}/bin/bash
  echo "3e56c1a0867aa04cbca948b3664fcac5d51275865cd044a45a3fd6ce636ee914  -"
  EOF
  cat >$TMPDIR/bin/grep <<EOF
  #!${pkgs.bash}/bin/bash
  [ "\$*" = "-qw avx2 /proc/cpuinfo" ] && exit 0
  exec ${pkgs.gnugrep}/bin/grep "\$@"
  EOF
  chmod +x $TMPDIR/bin/*
  export PATH=$TMPDIR/bin:${pkgs.coreutils}/bin:${pkgs.gnused}/bin:${pkgs.gnugrep}/bin
  export HOME=$TMPDIR/home state=$TMPDIR/state saves_state=$TMPDIR/larp target=$TMPDIR/dump
  unset GOTG_PROTON GOTG_GPU_VENDOR LARP_MNK LARP_DUALSENSE LARP_SDL PROTON_FORCE_NVAPI
  mkdir -p $target/game && touch $target/game/game_scarlett_master.exe
  # This build's prefix, initialised and holding the compiler already.
  pfx=$state/vodka-continued/pfx
  mkdir -p $pfx/pfx/drive_c/windows/system32 && touch $pfx/pfx/system.reg
  truncate -s 2000000 $pfx/pfx/drive_c/windows/system32/d3dcompiler_47.dll
  card() { export GOTG_DRM_DIR=$TMPDIR/drm-$1; mkdir -p $GOTG_DRM_DIR/card0/device; echo "$2" >$GOTG_DRM_DIR/card0/device/vendor; }
  play() { rm -f $TMPDIR/argv $TMPDIR/env; ${pkgs.bash}/bin/bash -euo pipefail ${launch} 2>$TMPDIR/log; }
  envof() { sed -n "s/^$1=//p" $TMPDIR/env; }

  card nvidia 0x10de
  play || fail "the launch failed: $(cat $TMPDIR/log)"
  w() { printf 'Z:%s' "''${1//\//\\}"; }
  want=$(printf '%s\n' "$(w ${pkg}/share/vodka-continued/vodka-continued.exe)" run \
    "$(w $target/game/game_scarlett_master.exe)" --execute --console series-x)
  [ "$(cat $TMPDIR/argv)" = "$want" ] || fail "argv: wanted $want, got $(cat $TMPDIR/argv)"
  echo "umu-run was handed:" && cat $TMPDIR/argv
  grep -q "vodka-continued: graphics card nvidia" $TMPDIR/log || fail "log: $(cat $TMPDIR/log)"
  [ "$(envof PROTONPATH)" = ${ge} ] || fail "not the pinned GE: $(envof PROTONPATH)"
  [ "$(envof WINEPREFIX)" = $pfx ] || fail "prefix: $(envof WINEPREFIX)"
  [ "$(envof LARP_DATA_DIR)" = "$(w $state/vodka-continued/data)" ] || fail "data: $(envof LARP_DATA_DIR)"
  [ "$(envof LARP_DLSS_PATH)" = "$(w /nonexistent/larp/share/larp/bin/dlss)" ] || fail "dlss: $(envof LARP_DLSS_PATH)"
  [ "$(envof PROTON_FORCE_NVAPI)" = 1 ] || fail "NVAPI off on NVIDIA"
  for k in LARP_MNK LARP_DUALSENSE LARP_SDL; do
    [ "$(envof $k)" = 0 ] || fail "$k: $(envof $k)"
  done
  # larp's saves, the folders it reads under its own data directory.
  for d in saves storage; do
    [ "$(readlink $state/vodka-continued/data/7952987A/$d)" = $saves_state/larp/data/7952987A/$d ] || fail "$d not larp's"
  done
  [ ! -e $state/vodka-continued/data/settings.ini ] || fail "a settings.ini was written for it"

  # Elsewhere no NVAPI; a player's own keyboard choice wins.
  card amd 0x1002
  LARP_MNK=1 play || fail "AMD: $(cat $TMPDIR/log)"
  [ -z "$(envof PROTON_FORCE_NVAPI)" ] || fail "NVAPI forced on AMD"
  [ "$(envof LARP_MNK)" = 1 ] || fail "LARP_MNK=1 overridden"

  # A real saves folder where the link belongs: refused, nothing started.
  rm $state/vodka-continued/data/7952987A/saves && mkdir $state/vodka-continued/data/7952987A/saves
  ! play || fail "a split-off saves folder was played"
  [ ! -e $TMPDIR/argv ] || fail "umu-run ran beside a split-off saves folder"
  grep -q "is a folder, not the link" $TMPDIR/log || fail "log: $(cat $TMPDIR/log)"
  touch $out
''
