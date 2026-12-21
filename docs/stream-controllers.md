# Controllers while streaming: the client's setup, played on the host

Controllers are set up once, on the client: seats, walks, second inputs, player
order. While streaming, the host plays what the client sends and draws no
overlay of its own. Decided by the owner (2026-12-20): map on the client, and
keep a killswitch on the host with no picture.

## What was wrong

- Before Moonlight started, the picker stopped its danstick, and
  `gotg stream play` hid the clones' `0x045e/0x028e` from Moonlight (#133).
  Moonlight sent the raw pad.
- The client ran no killswitch during the stream, so the overlay people saw
  was the host's, drawn into the video. It had the host's seats, walked
  Sunshine's pads again, and asked for a join hold. Bindings made on the
  client never reached the game.

## How it works now

1. **The picker keeps danstick for a stream.** Seats survive the hand-off to
   `gotg stream play` (`app.py`).
2. **An overlay beside Moonlight** (`stream_client_overlay_start`): the
   client starts `gotg-killswitch --pid <stream play> --stream-seats 4
   --platform <console>` before Moonlight. Joining, rebinding, reordering, the
   Stream settings (#155) and Exit all happen here. Exit stops `gotg stream
   play`, which quits the host's app, and the host pushes the saves.
3. **Moonlight sees the seated clones alone.** `--stream-seats` asks danstick for the
   360 identity and a reserved clone per seat, and writes the seats on the air to
   `$XDG_RUNTIME_DIR/gotg/stream-pads/seats.json` (`sending.rs`). Moonlight runs
   under bwrap over a `/dev/input` of its own: one link per seated clone, named
   `event<9000 + seat>`, kept current by `stream_pads_sync`, and the patched Moonlight
   (`moonlight-seat-slots.patch`) gives that clone gamepad slot seat - 1. Steam's
   variables are taken out of its environment: with
   `SDL_GAMECONTROLLER_ALLOW_STEAM_VIRTUAL_GAMEPAD` set, SDL opens every Steam
   virtual pad (28de:11ff) whatever the EXCEPT list says, which is how a docked
   Deck sent eleven pads on 2026-12-21. The stream log and `gotg stream status`
   say `sending N pad(s): ...`.
4. **The host relays** (`GOTG_KILLSWITCH_RELAY=1` in `stream_game_play`, so
   `gotg-killswitch --relay`): no painter, no menu, no chords, no walk.
   SIGUSR1 is still Exit. Its `seating` carries
   `arrive: ["Sunshine ", "Wolf "]` (danstick#17). Those virtual pads take seats
   as they appear, in node order, with no hold and no capture: they carry the
   client's mapping already. One that has pressed nothing since it was seated
   gives its seat to an arriving pad somebody presses, and an arrival with every
   seat taken is logged as an error (danstick#22). Sunshine names each pad by the
   client's seat (`Sunshine P2 ...`, `sunshine-client-seat.patch`) and the relay
   moves a pad that arrived out of turn into that seat (`ordering.rs`), so a
   reorder on the client is the same order on the host.
5. **Any pad opens the menu.** L+R+Select on a pad that holds no seat opens the
   client's menu as that pad's: it is drawn as its own controller (by ids, then
   name, then family) in the first free seat, and A there seats it
   (`seat_pad`). From it the seats can be moved and removed as from any seat.
   The client's seats are what Moonlight sends (step 3), so the host follows.

The cluster's "GOTG" app (a picker on the host) is unchanged: its own overlay
picks the game there.

## Tests

- Rust: `--relay` and `--stream-seats` parsing, the `arrive` seating line,
  `borrowing.rs`.
- bats: `stream-client.bats` (the overlay before Moonlight, the EXCEPT list,
  Steam's list unset; no overlay without danstick), `killswitch.bats`
  (`--relay`), `stream.bats` (the host session sets the relay).
- danstick: `seating_arrive.rs` and the daemon's seating tests.
- `nix run .#controllers-cluster -- -k stream` (owner/cluster).

## QA (owner, Deck to desktop)

Before streaming, bind a button differently in the client's overlay. Then
stream a 2-player N64 game (`n64/...mario_kart_64`) and check:
- the rebound button works on the host;
- no bar, menu or walk shows in the host's picture;
- a second pad held in the client's overlay joins as player 2;
- Exit from the client's overlay ends the host's game and pushes the saves;
- back in the picker, both seats are still there.
