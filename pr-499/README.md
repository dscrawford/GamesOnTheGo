PR 499 visuals, drawn by the real `gotg-killswitch --paint` under headless sway.

- `frames.rs` (branch) / `frames-before.rs` (development): copy into
  `rust/crates/gotg-killswitch/tests/zz_frames.rs`, run with `VIZ_OUT=dir cargo test -p gotg-killswitch --test zz_frames`.
- `KS=<built gotg-killswitch> ./shot.sh X.bin X.png settings-table.json` paints a frame.
- `ba.sh NAME TITLE` puts before/NAME.png beside after/NAME.png.
