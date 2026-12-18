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
