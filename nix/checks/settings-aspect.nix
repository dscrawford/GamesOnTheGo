# RetroArch (env-n64, env-snes) and ares (env-snes-ares) offer a next-launch Aspect row in
# place of gamescope's Scaling, and a launch hands them the kept choice.
{ pkgs, packages }:
let
  quiet = pkgs.writeShellScript "retroarch-quiet" "exit 0";
in
pkgs.runCommand "check-settings-aspect" { nativeBuildInputs = [ pkgs.jq ]; } ''
  fail() {
    echo "FAIL: $*" >&2
    exit 1
  }
  export HOME=$TMPDIR
  for env in ${packages.env-n64} ${packages.env-snes} ${packages.env-snes-ares}; do
    table=$env/share/gotg/settings.json
    jq -e '[.rows[].id] | index("video.scaler") | not' "$table" >/dev/null ||
      fail "$table still offers gamescope's Scaling"
    jq -e '.rows[] | select(.id == "video.aspect") | .apply
      == {via: "launch", at: "{state}/settings/video.aspect"}' "$table" >/dev/null ||
      fail "$table has no next-launch Aspect row"
  done

  state=$TMPDIR/n64
  cfg=$state/config/retroarch/gotg.cfg
  launch() {
    GOTG_ENV_STATE=$state GOTG_RETROARCH_BIN=${quiet} ${packages.env-n64}/bin/gotg-play /nowhere/game.z64 \
      >launch.log 2>&1 || fail "the n64 launch: $(tail -5 launch.log)"
  }
  launch
  ! grep -q aspect_ratio_index "$cfg" || fail "an aspect nobody chose: $(grep aspect "$cfg")"
  mkdir -p "$state/settings"
  for pair in stretch:24 4x3:0 core:22; do
    echo "''${pair%:*}" >"$state/settings/video.aspect"
    launch
    grep -qxF "aspect_ratio_index = \"''${pair#*:}\"" "$cfg" ||
      fail "''${pair%:*} was not written: $(grep aspect "$cfg")"
  done

  # ares is this launcher's own binary, so its command line is read from the
  # trace; with no display it then fails by itself.
  state=$TMPDIR/snes
  mkdir -p "$state/settings"
  echo stretch >"$state/settings/video.aspect"
  GOTG_ENV_STATE=$state timeout 20 bash -x ${packages.env-snes-ares}/bin/gotg-play /nowhere/game.sfc >trace.log 2>&1 || true
  grep -q '^+ exec .*--setting Video/Output=Stretch .*game.sfc' trace.log ||
    fail "ares was not given the stretch: $(grep '^+ exec' trace.log)"
  touch $out
''
