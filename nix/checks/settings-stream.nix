# The overlay's Stream rows, carried out on a real stream: Sunshine on an
# Xvfb with x264, paired with GOTG's own Moonlight under cage (software decode,
# lavapipe), driven by the client's own `stream_play_moonlight`. Each pick goes
# through `gotg-killswitch --apply` (the menu's worker): apply.json, the
# client's reconnect, then the read-back from Moonlight's log, and Sunshine's
# own log of the mode and bitrate it was asked for.
{ pkgs, packages }:
let
  mesa = pkgs.mesa;
  # GOTG's Moonlight, pointed at lavapipe and the software decoder: the check
  # has no GPU and no /run/opengl-driver.
  moonlight = pkgs.writeShellScript "moonlight-software" ''
    export VK_DRIVER_FILES=${mesa}/share/vulkan/icd.d/lvp_icd.x86_64.json PLVK_ALLOW_SOFTWARE=1
    export LIBGL_DRIVERS_PATH=${mesa}/lib/dri
    export __EGL_VENDOR_LIBRARY_FILENAMES=${mesa}/share/glvnd/egl_vendor.d/50_mesa.json
    export QT_QPA_PLATFORM=''${QT_QPA_PLATFORM:-wayland} SDL_VIDEODRIVER=wayland
    [ "$1" != stream ] || set -- "$@" --video-decoder software
    exec ${pkgs.lib.getExe packages.stream-client.moonlight-qt} "$@"
  '';
  # The client's stream loop as `gotg stream play` runs it, with no service:
  # the host is this machine, and a hold is only noted.
  client = pkgs.writeShellScript "stream-client" ''
    export GOTG_LIB=${../../src/client/lib} GOTG_MOONLIGHT=${moonlight}
    source "$GOTG_LIB/all.sh"
    stream_request_hold() { echo "hold $*" >>"$TMPDIR/holds"; }
    STREAM_LIVE=(127.0.0.1 docked 1280x800 balanced "" 0 0)
    stream_play_moonlight 127.0.0.1:47989 1280x800 60 0
  '';
in
pkgs.runCommand "check-settings-stream"
  {
    nativeBuildInputs = with pkgs; [
      sunshine
      xvfb
      pulseaudio
      cage
      curl
      jq
      gawk
      procps
      util-linux
      packages.gotg-killswitch
    ];
  }
  ''
    fail() {
      echo "FAIL: $*" >&2
      tail -n 30 "$GOTG_STATE_DIR/stream-client.log" >&2 || true
      grep -a "Fatal\|Error" sun/sunshine.log | tail -n 20 >&2 || true
      exit 1
    }
    export HOME=$TMPDIR XDG_RUNTIME_DIR=$TMPDIR/run GOTG_SYS=$TMPDIR/sys
    export GOTG_CONFIG_DIR=$TMPDIR/config GOTG_STATE_DIR=$TMPDIR/state
    export GOTG_STREAM_PADS=one GOTG_STREAM_VSYNC=off GOTG_EXTERNAL_DISPLAY=1 GOTG_STREAM_RESOLUTION=1280x800
    mkdir -p run sun "$GOTG_SYS" "$GOTG_STATE_DIR"
    chmod 700 run

    # The host: a desktop the size of a Deck's screen, and its sound.
    Xvfb :41 -screen 0 1280x800x24 -nolisten tcp >xvfb.log 2>&1 &
    pulseaudio -n --daemonize=no --exit-idle-time=-1 -L module-native-protocol-unix \
      -L "module-null-sink sink_name=sink-sunshine" >pulse.log 2>&1 &
    cat >sun/sunshine.conf <<EOF
    capture = x11
    encoder = software
    sw_preset = ultrafast
    origin_web_ui_allowed = pc
    min_log_level = debug
    audio_sink = sink-sunshine
    file_apps = $PWD/sun/apps.json
    credentials_file = $PWD/sun/creds.json
    file_state = $PWD/sun/state.json
    log_path = $PWD/sun/sunshine.log
    pkey = $PWD/sun/key.pem
    cert = $PWD/sun/cert.pem
    EOF
    echo '{"env": {}, "apps": [{"name": "GOTG game", "image-path": ""}]}' >sun/apps.json
    export DISPLAY=:41
    sunshine sun/sunshine.conf --creds gotg check >/dev/null 2>&1
    sunshine sun/sunshine.conf >sun/out.log 2>&1 &
    api() { curl -sk -u gotg:check -H 'Content-Type: application/json' "$@" https://localhost:47990/api/pin; }
    for _ in $(seq 240); do api >/dev/null && break; sleep 0.5; done
    unset DISPLAY

    # Paired as `gotg stream pair` leaves it: Moonlight's config under the client's.
    # Its CLI never exits after the last step; the app list it then fetches is
    # only given to a paired client, so that is the mark.
    home="$GOTG_CONFIG_DIR/stream/moonlight"
    paired() { grep -qs 'apps.size=' "$home/Moonlight Game Streaming Project/Moonlight.conf"; }
    # Sunshine's side: the client it now trusts, named by the PIN we sent.
    trusted() {
      curl -sk -u gotg:check https://localhost:47990/api/clients/list |
        jq -e '.named_certs | any(.name == "check")' >/dev/null
    }
    # One attempt: Moonlight asks, and the PIN goes to Sunshine only once its
    # request is listed as pending; never before, and once per request. The
    # attempt ends paired on both sides, rejected (Moonlight says "Incorrect
    # PIN" and unpairs, as on #271), or after 2 minutes.
    pair_once() {
      local sent="" id
      XDG_CONFIG_HOME="$home" QT_QPA_PLATFORM=offscreen ${moonlight} pair 127.0.0.1 --pin 4321 >pair.log 2>&1 &
      local pid=$!
      for _ in $(seq 240); do
        id="$(api | jq -r '.pairings[-1].id // empty')"
        if [ -n "$id" ] && [ "$id" != "$sent" ]; then
          echo "PIN for $id: $(api -X POST -d "{\"pairing_id\": \"$id\", \"pin\": \"4321\", \"name\": \"check\"}")" >>pin.log &
          sent="$id"
        fi
        if paired && trusted; then
          kill "$pid" 2>/dev/null || true
          return 0
        fi
        if grep -q "Incorrect PIN" pair.log || ! kill -0 "$pid" 2>/dev/null; then
          break
        fi
        sleep 0.5
      done
      kill "$pid" 2>/dev/null || true
      return 1
    }
    for attempt in 1 2; do
      pair_once && break
      echo "pairing attempt $attempt failed" >&2
      [ "$attempt" = 2 ] || cp pair.log pair-1.log
    done
    paired && trusted || {
      echo "Moonlight, first attempt:" >&2
      grep -av "Executing request" pair-1.log | tail -n 15 >&2 || true
      echo "Moonlight:" >&2
      tail -n 30 pair.log >&2
      echo "PIN submissions:" >&2
      cat pin.log >&2 || true
      echo "Sunshine:" >&2
      grep -av CAP_SYS_ADMIN sun/sunshine.log | tail -n 40 >&2
      fail "Moonlight never paired"
    }

    # The client, streaming at Balanced and the preset's 60 fps, as the overlay beside it sees it.
    WLR_BACKENDS=headless WLR_RENDERER=pixman WLR_LIBINPUT_NO_DEVICES=1 \
      cage -- ${client} >cage.log 2>&1 &
    live=$XDG_RUNTIME_DIR/gotg/stream
    on_screen() {
      for _ in $(seq 120); do
        jq -e --arg m "$1" '.resolution == $m' "$live/stats.json" >/dev/null 2>&1 &&
          jq -e '.reconnecting == false' "$live/stream.json" >/dev/null 2>&1 && return 0
        sleep 0.5
      done
      fail "never streamed at $1: $(cat "$live/stats.json" 2>/dev/null)"
    }
    on_screen 1280x800
    echo '{"rows": []}' >none.json

    # <id>=<value>: applied as the menu applies it, and read back as the choice.
    pick() {
      said="$(gotg-killswitch --apply none.json "$1")" || fail "$1: $said"
      echo "$said" | tee -a picks.txt
      case "$said" in "$1 now=''${1#*=} "*) ;; *) fail "$1 read back as: $said" ;; esac
    }
    # <WxH> <fps>: the mode Moonlight last asked Sunshine for, by Sunshine's log.
    host_mode() {
      grep -a 'Debug: mode -- ' sun/sunshine.log | tail -n 1 | grep -q -- "-- $1x$2" ||
        fail "Sunshine was last asked for $(grep -a 'Debug: mode -- ' sun/sunshine.log | tail -n 1)"
    }
    host_kbps() {
      for _ in $(seq 20); do
        b="$(grep -a 'Streaming bitrate is' sun/sunshine.log | tail -n 1 | awk '{print $NF}')"
        [ -n "$b" ] && [ "$b" -le $(($1 * 1000)) ] && return 0
        sleep 0.5
      done
      fail "Sunshine streams at $b bps, over $1 kbps"
    }
    host_mode 1280x800 60

    pick stream.preset=low
    host_mode 1152x720 60
    pick stream.fps=30
    host_mode 1152x720 30
    pick stream.bitrate=5000
    host_kbps 5000
    jq -e '.docked == {preset: "low", fps: 30, bitrate: 5000}' "$GOTG_CONFIG_DIR/stream/client-settings.json" |
      grep -q true || fail "not kept for the display: $(cat "$GOTG_CONFIG_DIR/stream/client-settings.json")"
    pick stream.preset=balanced
    host_mode 1280x800 30

    mkdir -p $out
    grep -a 'Debug: mode -- \|Streaming bitrate is' sun/sunshine.log >$out/sunshine.txt
    grep -a 'Video stream is\|Video bitrate' "$GOTG_STATE_DIR/stream-client.log" >$out/moonlight.txt
    cp picks.txt $out/
    pkill -x cage || true
    pkill -x sunshine || true
  ''
