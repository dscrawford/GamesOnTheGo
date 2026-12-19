
@test "zz capture" {
  make_stub "$TEST_TMP/no-tailscale" '[ "$*" = "ip -4" ] && echo 100.122.87.62'
  make_stub "$GOTG_IP" 'echo "1.1.1.1 via 192.168.0.1 dev eth0 src 192.168.0.59 uid 1000"'
  export GOTG_TAILSCALE="$TEST_TMP/no-tailscale"
  {
    echo '$ tailscale ip -4'; "$GOTG_TAILSCALE" ip -4
    echo '$ gotg stream host --name desktop'
    "$GOTG_BIN" stream host --name desktop 2>&1 | grep -E 'streaming with'
    echo '$ grep ExecStart ~/.config/systemd/user/gotg-stream-bridge.service'
    grep ExecStart "$XDG_CONFIG_HOME/systemd/user/gotg-stream-bridge.service" | sed "s|$GOTG_STATE_DIR|~/.local/state/gotg|"
    make_stub "$GOTG_SYSTEMCTL" 'case "$*" in *is-active*) echo active ;; esac'
    echo '$ gotg stream status | grep -E "^(host|browser|offers)"'
    "$GOTG_BIN" stream status 2>&1 | grep -E '^(host|browser|offers) '
  } >"$CAPTURE_OUT"
}
