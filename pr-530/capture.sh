#!/usr/bin/env bash
# capture.sh <tree> <out>: the units `gotg stream host` writes in <tree>, enabled and verified.
set -euo pipefail
tree="$1" out="$2" SD=/nix/store/4hkhxjgvcdww7ahaiwnld5klv4m7f6py-systemd-262.2
t="$(mktemp -d)"; cp "$tree"/tests/client/helper.bash "$t/"
sed '/^@test /,$d' "$tree/tests/client/stream.bats" >"$t/cap.bats"
cat >>"$t/cap.bats" <<'B'
@test capture {
  gotg stream host --name desk
  [ "$status" -eq 0 ]
  cp -r "$XDG_CONFIG_HOME/systemd/user" "$CAP_DIR/units"
}
B
mkdir -p "$out"; rm -rf "$out/units"
PATH=/workspace/viz/bin:$PATH GOTG_BIN="$tree/src/client/bin/gotg" CAP_DIR="$out" bats "$t/cap.bats" >/dev/null
d="$out/enabled"; rm -rf "$d"; mkdir -p "$d"; cp "$out"/units/*.service "$d/"
for u in "$d"/*.service; do sed -n 's/^WantedBy=//p' "$u" | while read -r w; do mkdir -p "$d/$w.wants"; ln -sf "../${u##*/}" "$d/$w.wants/"; done; done
{
  for u in "$d"/*.service; do echo "# ${u##*/}"; grep -E '^(After|Before|PartOf|BindsTo|WantedBy)=' "$u"; done
  echo; echo '$ systemd-analyze --user verify graphical-session.target'
  SYSTEMD_UNIT_PATH="$d:$SD/example/systemd/user" XDG_RUNTIME_DIR="$t" $SD/bin/systemd-analyze --user --man=no verify graphical-session.target 2>&1 | sed "s#$d/##g" || true
  echo "exit ${PIPESTATUS[0]}"
} >"$out/capture.txt"
