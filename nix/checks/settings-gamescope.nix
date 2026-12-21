# The overlay's gamescope settings, carried out on a real gamescope through
# `gotg-killswitch --apply` (the menu's own worker) and measured in its frames.
#
# A VM because gamescope on lavapipe exports every flippable texture as a
# dma-buf and needs /dev/udmabuf for it (rendervulkan.cpp), which no build
# sandbox has. The game is a 640x480 checkerboard of single pixels in a
# 1280x800 output: the scaler moves its edges, and the filter decides whether
# the scaled squares stay black and white or blur to grey.
{ pkgs, packages }:
let
  table = pkgs.writeText "settings.json" (
    builtins.toJSON (import ../../src/client/env/machinery/settings.nix)
  );
in
pkgs.testers.runNixOSTest {
  name = "settings-gamescope";
  nodes.machine = {
    boot.kernelModules = [ "udmabuf" ];
    hardware.graphics.enable = true;
    virtualisation = {
      memorySize = 3072;
      cores = 2;
    };
    users.users.player = {
      isNormalUser = true;
      extraGroups = [
        "video"
        "render"
      ];
    };
    services.udev.extraRules = ''KERNEL=="udmabuf", MODE="0666"'';
    environment.systemPackages = [
      pkgs.gamescope
      pkgs.imagemagick
      pkgs.feh
      pkgs.xorg.xprop
      packages.gotg-killswitch
    ];
  };
  testScript = ''
    machine.wait_for_unit("multi-user.target")
    machine.succeed("mkdir -p -m 700 /run/user/1000 && chown player /run/user/1000")
    machine.succeed("su player -c 'magick -size 640x480 pattern:gray50 -monochrome /tmp/board.png'")
    env = "XDG_RUNTIME_DIR=/run/user/1000"
    machine.succeed(
        f"su player -c '{env} gamescope --backend headless -W 1280 -H 800 -w 640 -h 480"
        " -- feh --geometry 640x480 /tmp/board.png >/tmp/gamescope.log 2>&1 &'"
    )
    machine.wait_until_succeeds("grep -q 'Starting Xwayland on' /tmp/gamescope.log", timeout=300)
    display = machine.succeed("grep -o 'Starting Xwayland on :[0-9]*' /tmp/gamescope.log | head -1 | grep -o ':[0-9]*'").strip()
    x = f"su player -c '{env} DISPLAY={display} GAMESCOPE_WAYLAND_DISPLAY=gamescope-0 "
    machine.sleep(10)

    def shot(name):
        """A frame from gamescope itself: its size, the board's box, its colours."""
        saved = "grep -c 'Screenshot saved to /tmp/gamescope.png' /tmp/gamescope.log"
        before = int(machine.execute(saved)[1].strip() or 0)
        # Type 3 (full composition) via the root window: gamescopectl drops the type.
        machine.succeed(x + "xprop -root -f GAMESCOPECTRL_REQUEST_SCREENSHOT 32c -set GAMESCOPECTRL_REQUEST_SCREENSHOT 3'")
        try:
            machine.wait_until_succeeds(f"test $({saved}) -gt {before}", timeout=60)
        except Exception:
            print(machine.execute("tail -40 /tmp/gamescope.log")[1])
            raise
        machine.succeed(f"cp /tmp/gamescope.png /tmp/{name}.png")
        size, box, colours = machine.succeed(f"magick /tmp/{name}.png -format '%wx%h %@ %k' info:").split()
        machine.copy_from_machine(f"/tmp/{name}.png")
        print(f"{name}: frame {size}, board {box}, {colours} colours")
        return box, int(colours)

    def apply(*pairs):
        out = machine.succeed(x + "gotg-killswitch --apply ${table} " + " ".join(pairs) + "'")
        print(out)
        for pair in pairs:
            assert f"{pair} now={pair.split('=')[1]} " in out, f"read-back of {pair}: {out}"
        machine.sleep(2)

    apply("video.scaler=fit", "video.filter=nearest")
    fit, sharp = shot("fit-nearest")
    apply("video.scaler=stretch")
    stretch, _ = shot("stretch-nearest")
    apply("video.filter=linear")
    _, smooth = shot("stretch-linear")
    apply("video.fps_limit=30", "video.fps_limit=off")

    print(f"fit {fit}, stretch {stretch}, colours nearest {sharp} linear {smooth}")
    # 640x480 fit into 1280x800 is 1067x800 centred; stretched it fills.
    width, height = (int(n) for n in fit.split("+")[0].split("x"))
    assert abs(width - 1067) <= 2 and height == 800, f"fit is not 4:3 in the middle: {fit}"
    width, height = (int(n) for n in stretch.split("+")[0].split("x"))
    assert width >= 1278 and height == 800, f"stretch left bars: {stretch}"
    assert sharp <= 4, f"nearest should keep black and white: {sharp} colours"
    assert smooth > sharp, f"linear should blend: {smooth} vs {sharp}"

    machine.fail(x + "gotg-killswitch --apply ${table} video.scaler=sideways'")
  '';
}
