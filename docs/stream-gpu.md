# A game on the GPU in a cluster session

Findings from the cluster-host card (Wolf `1794ab4` on node3, GTX 1080 Ti,
driver 580.196.07), for the one-game-per-stream design. What is measured is
marked so; the rest is to be verified on node3 before it is built on.

## Where things stand

- **Encoding is on the GPU.** Wolf picks `nvcodec` for H.264 and H.265 once
  it has CUDA 12's nvrtc (`nix/wolf.nix`, `GST_CUDA_NVRTC_LIBNAME`). Measured
  on node3: `Using h265 encoder: nvcodec`, one NVENC session in `nvidia-smi`.
- **Rendering is not.** The picker-in-cage session runs cage with pixman and
  nixpkgs' mesa in software (`GOTG_FOREIGN_GL=1 LIBGL_ALWAYS_SOFTWARE=1`),
  because the node's GL could not draw into the shm buffers pixman takes. On
  node3 every renderer failed with `Parameter 'renderer' is invalid`;
  reproduced in a sandbox. cage's Xwayland has no GL: `xwayland glamor:
  failed to setup GBM backend, falling back to sw accel`, and earlier
  `extension "GLX" missing`.
- **Azahar aborted** (`gotg-play: line 258: … Aborted (core dumped) …azahar`),
  very likely because `src/client/env/3ds.nix` sets `QT_QPA_PLATFORM=xcb` and
  the session unset `DISPLAY` so the picker would stay on Wayland. Qt's xcb
  plugin then cannot connect and aborts. Not read from the game's own log,
  which is on the PVC under the session's home; confirm there
  (`qt.qpa.xcb: could not connect to display`). With `DISPLAY` set it would
  have reached an X server with no GL, so it would have failed either way.

## What the pod already has

- node3's NVIDIA userspace, mounted by CDI (`nvidia.com/gpu-all`) at its own
  store path (`/nix/store/…-nvidia-x11-580.196.07`; Wolf's init logged
  `Nvidia driver detected (…/lib/libnvidia-allocator.so.1)`). It must be
  this one: the userspace has to match node3's kernel module exactly, so a
  nixpkgs `nvidia_x11` will not do.
- Wolf's init writes the loader files in its image's own dirs: the GBM link
  (`/usr/lib64/gbm/nvidia-drm_gbm.so`), `10_nvidia.json` (EGL), `nvidia_icd.json`
  (Vulkan) and `10_nvidia_wayland.json` (EGL's Wayland platform). Nix-built
  programs do not read those dirs: libglvnd, the Vulkan loader and GBM look
  under `/run/opengl-driver` on NixOS, which the pod does not have.
- Wolf's compositor takes dmabufs from its clients, and encodes from the GPU
  (zero copy).

## The three shapes

| | GPU for the game | X11 games (Azahar) | Overlay | Notes |
|---|---|---|---|---|
| **gamescope** as Wolf's app, the game inside it | Vulkan on NVIDIA; its Xwayland too | yes, gamescope's Xwayland | killswitch's `gamescope` path (`GAMESCOPE_EXTERNAL_OVERLAY`), as on a Deck in Game Mode | How Wolf's own Steam app runs. Recommended. |
| **cage on the GPU** (`WLR_RENDERER=gles2`) | GLES on NVIDIA's GBM; Xwayland via glamor | yes | killswitch's X11 path (works today, in software) | wlroots nested on NVIDIA is less trodden |
| **The game as Wolf's client**, no nesting | EGL on NVIDIA's Wayland platform | no X server | none: Wolf's compositor offers `xdg_shell` alone, and a second window takes focus | What ran on #55, without games |

For one game per stream, gamescope fits best:
- Wolf starts `gamescope … -- <the game's launcher>`.
- The game gets GPU GL/Vulkan, and X11 if it wants it.
- The overlay draws through the way already graded on a Deck.
- Wolf still encodes gamescope's dmabufs on the GPU.

## What it needs, all of it to verify on node3

1. Nix programs see the NVIDIA userspace. In the wolf container, link
   `/run/opengl-driver` to the CDI-mounted `nvidia-x11` path, then check
   `ls /run/opengl-driver/{lib,share/glvnd/egl_vendor.d,share/vulkan/icd.d}`.
   If CDI mounts single files rather than the whole package, build the same
   tree from those files instead. `GBM_BACKENDS_PATH` and `egl-wayland`
   (`libnvidia-egl-wayland.so.1`) must be found as well.
2. `vulkaninfo --summary` and `eglinfo` (nixpkgs) in the wolf container
   report the 1080 Ti, not llvmpipe.
3. gamescope nested in Wolf's compositor: a Wolf app
   `gamescope -W 1280 -H 800 -- vkcube`, then `glxgears` inside it through
   gamescope's Xwayland. Both must run on the GPU and reach the stream.
4. Azahar with `QT_QPA_PLATFORM=xcb` inside that gamescope.
5. The killswitch over it: `overlay up (gamescope, …)`, a join bar, and the
   L+R+Select menu in the game.

## What stays true whatever the shape

- `/dev/input` has one writer (`gotg-stream-host nodes`): exactly the uinput
  devices of the wolf container's own processes, anything else removed, never
  on a devtmpfs (#60). Measured on node3: node3's 20 nodes removed, only
  `event18-22`/`js0-4` kept.
- Every paired client gets Xbox pads (uinput); a Deck's gyro is lost.
- A killswitch that cannot draw starts no button walk, so an unmapped pad
  plays with danstick's mapping instead of being held back (#63).
- The library's GOTG is pinned to the image's commit, so a game's client and
  killswitch are the image's (#63).

## E6: the runs (card 8)

On node3, against an image built from `feat/stream-game-cluster` and rolled to
`gotg-stream-dscrawford` (namespace `default`). Steps 1-3 need nothing from
the service; 4-5 need card 2's `/stream/requests`, so `gotg-proxy` and
`gotg-web` rolled out first.

```bash
W="kubectl -n default exec deploy/gotg-stream-dscrawford -c wolf --"
H=/nix/var/gotg/hosts/dscrawford/bin
NIXC=$'experimental-features = nix-command flakes\nbuild-users-group =\nsandbox = false'
```

1. **The tree.** On node3, CDI bind-mounts the node's own `/run/opengl-driver`
   read-only (first run, 2026-12-18). `gpu` uses it as it is. It writes only
   what the tree lacks under `/run/gotg/gpu`, and `env` there names those files
   for the game's gamescope.
   ```bash
   kubectl -n default logs deploy/gotg-stream-dscrawford -c wolf | grep -E 'opengl-driver|Vulkan ICD|EGL Wayland|NVIDIA'
   $W sh -c 'ls /run/opengl-driver/share/vulkan/icd.d; cat /run/gotg/gpu/env'
   ```
   Pass: `/run/opengl-driver: the node's NVIDIA userspace, used as mounted`, no
   `rm:` lines, and `Vulkan ICD:` names either the tree's `nvidia_icd*.json` or
   `/run/gotg/gpu/nvidia_icd.json` (then `env` has `VK_DRIVER_FILES`).
2. **The 1080 Ti, not llvmpipe.**
   ```bash
   $W env NIX_CONFIG="$NIXC" $H/nix shell nixpkgs#vulkan-tools nixpkgs#mesa-demos -c \
     sh -c 'vulkaninfo --summary | grep -E "deviceName|driverName"; eglinfo -B -p surfaceless | grep -iE "vendor|renderer"'
   ```
   Pass: `NVIDIA GeForce GTX 1080 Ti`, driver `NVIDIA` in both.
3. **gamescope nested in Wolf's compositor**, as the game app runs it (`game-run`).
   Add a test app once, then restart the pod (Wolf reads its config at start):
   ```bash
   $W sh -c 'cat >/etc/wolf/e6.sh && chmod +x /etc/wolf/e6.sh' <<EOF
   #!/bin/bash
   export PATH=$H:\$PATH NIX_CONFIG='$NIXC'
   exec gotg-stream-host game-run nix shell nixpkgs#vulkan-tools nixpkgs#mesa-demos -c \
     sh -c 'vkcube & glxgears -info; wait'
   EOF
   $W sh -c 'printf "\n[[profiles.apps]]\ntitle = \"E6\"\nstart_virtual_compositor = true\nstart_audio_server = true\n\n[profiles.apps.runner]\ntype = \"process\"\nrun_cmd = \"/etc/wolf/e6.sh\"\n" >>/etc/wolf/cfg/config.toml'
   kubectl -n default rollout restart deploy/gotg-stream-dscrawford
   ```
   Start "E6" from a Moonlight (the Deck, or the desktop below). Pass: vkcube and
   glxgears in the stream at the client's size, `GL_RENDERER` naming the 1080 Ti in
   `kubectl logs … -c wolf`, one NVENC session in `nvidia-smi` on node3.
4. **Azahar under xcb in that gamescope.** Post a request, then start "GOTG game"
   within 60 s:
   ```bash
   curl -fsS -H "Authorization: Bearer <dscrawford's token>" -H 'Content-Type: application/json' \
     -d '{"host":"cluster","game":"3ds/eur.2in1_horses_3d_vol_3_my_riding_stables_3d_jumping_for_the_team_and_my_western_horse_3d","client":"deck"}' \
     https://gotg.dcraw.net/stream/requests
   ```
   Pass: the game plays; no `qt.qpa.xcb: could not connect to display` and no
   `Aborted` in the wolf log; `GET /stream/requests/<id>` reads `playing`, then
   `ended` after Moonlight quits.
5. **The overlay over it.** In that game: the wolf log has the killswitch's
   `overlay up (gamescope, …)`, holding a pad's button shows the join bar, and
   L+R+Select opens the menu.

6. **A client that leaves.** Kill the Moonlight streaming "GOTG" or "GOTG game"
   (`pkill -f moonlight`), without quitting the app. Pass: the inputs log has
   `its client left; ending it in 30s`, then `ended, nobody came back`;
   `$W pgrep -fa "gotg-ui|danstick|gotg-killswitch"` prints nothing; and a game's
   request reads `ended` "the stream closed" after its saves were pushed.

Then remove the test app (the `[[profiles.apps]]` "E6" block in
`/etc/wolf/cfg/config.toml` and `/etc/wolf/e6.sh`).

### Without a Deck: Moonlight on the owner's desktop

The desktop's Moonlight works as the client; a window is enough, and it can
also run headless.

```bash
ADDR=$(kubectl -n default exec deploy/gotg-stream-dscrawford -c beat -- printenv GOTG_STREAM_ADDRESS)
ML="nix run nixpkgs#moonlight-qt --"
# Once: pair. Moonlight waits for the PIN; the pod completes it.
QT_QPA_PLATFORM=offscreen $ML pair "$ADDR" --pin 4826 &
sleep 5; kubectl -n default exec deploy/gotg-stream-dscrawford -c wolf -- \
  /nix/var/gotg/hosts/dscrawford/bin/gotg-stream-host pair 4826; wait
# Each run: the request, then "GOTG game" within 60 s.
curl -fsS -H "Authorization: Bearer $(jq -r .token ~/.config/gotg/api.json)" \
  -H 'Content-Type: application/json' \
  -d '{"host":"cluster","game":"3ds/eur.2in1_horses_3d_vol_3_my_riding_stables_3d_jumping_for_the_team_and_my_western_horse_3d","client":"desktop"}' \
  https://gotg.dcraw.net/stream/requests
$ML stream "$ADDR" "GOTG game" --resolution 1280x720 --fps 60 --quit-after
```

Headless (nothing on the desktop's monitors): run the last line in a headless
cage, `WLR_BACKENDS=headless WLR_LIBINPUT_NO_DEVICES=1 nix run nixpkgs#cage --
nix run nixpkgs#moonlight-qt -- stream …`. The video then reaches nobody. The
pass checks read the wolf log, `nvidia-smi` and the request's state, and a
screenshot of the session comes from `grim` against cage's output
(`WAYLAND_DISPLAY` of that cage).
