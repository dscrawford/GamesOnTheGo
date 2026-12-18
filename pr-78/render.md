How these were made (PR #78):
- overlay-menu.png: menu_svg.rs, copied into rust/crates/gotg-killswitch/examples/ on master and on the PR branch:
  `cargo run --example menu_svg -- <focus> <a_fill> <flags>` (before: 4 0.6 0; after: 4 0.6 4 and 5 0 4), then rsvg-convert, then compose.py.
- picker-b.png: picker.py <src/ui> <out.png> <progress> against master (-1) and the branch (0, 0.6), SDL_VIDEODRIVER=dummy, then compose.py.
