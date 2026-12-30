# The painter with no GPU renderer under headless sway draws in software (wl_shm)
# and says so; it used to exit with "Window framebuffer support not available".
{ pkgs, packages }:
pkgs.runCommand "overlay-software"
  {
    nativeBuildInputs = [ pkgs.sway-unwrapped ];
  }
  ''
    export XDG_RUNTIME_DIR=$TMPDIR/xdg HOME=$TMPDIR
    mkdir -m 700 -p $XDG_RUNTIME_DIR
    export WLR_BACKENDS=headless WLR_RENDERER=pixman WLR_LIBINPUT_NO_DEVICES=1
    echo 'output HEADLESS-1 resolution 1280x800' >$TMPDIR/sway.conf
    sway -c $TMPDIR/sway.conf >$TMPDIR/sway.log 2>&1 &
    for _ in $(seq 100); do
      [ -S $XDG_RUNTIME_DIR/wayland-1 ] && break
      sleep 0.1
    done
    export WAYLAND_DISPLAY=wayland-1

    paint() {
      ${packages.gotg-killswitch}/libexec/gotg-killswitch --paint </dev/null >$TMPDIR/said 2>$TMPDIR/log
    }
    # No GPU userspace here, and the GPU renderers asked off besides.
    SDL_RENDER_DRIVER=software paint || { cat $TMPDIR/log $TMPDIR/sway.log; exit 1; }
    cat $TMPDIR/log
    grep -q 'overlay up (layer-shell, software)' $TMPDIR/log
    grep -qx up $TMPDIR/said
    touch $out
  ''
