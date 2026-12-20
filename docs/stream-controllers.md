# Controllers while streaming: the client's setup, played on the host (design)

Controllers are set up once, in the client's picker and overlay. While
streaming, the host plays what the client sends. It has no overlay of its own.

## What happens today

- Before Moonlight starts, the picker stops its danstick
  (`danstick.stop_own_daemon`, `app.py`). `gotg stream play` hides the clones'
  `0x045e/0x028e` from Moonlight (#133). That was meant to stop a Deck reaching
  the host as three players.
- So Moonlight sends the raw pad. On the host, `gotg play` starts its own
  danstick and killswitch: a join hold, a seat, and a walk for any pad the
  host has no walk for. The walks, seat order and second inputs set up on the
  client never reach the game.
- The client's overlay keeps running (it has the Stream section, #155), but its
  seats are gone, so what it shows is not what the host plays.

## Design (owner's decisions: map on the client; a headless killswitch on the host)

1. **The client keeps danstick for the stream.** The picker no longer stops
   its daemon before Moonlight. The seats, walks and order stay. A join, a
   rebind or a reorder mid-stream happens in the client's overlay, on the pad's
   own clone.
2. **Moonlight sees the clones and nothing else.** Before Moonlight starts,
   the picker's daemon switches its clones to `xbox360` identity with
   danstick's `identity`, which keeps every seat. Sunshine makes Xbox pads
   anyway, so this loses nothing. `gotg stream play` then hands Moonlight
   `SDL_GAMECONTROLLER_IGNORE_DEVICES_EXCEPT=0x045e/0x028e`, the same rule
   `danstick.sh` applies to a local launch with 360 clones. Raw pads are
   grabbed by danstick. Steam's wrapper (`28de:11ff`) and the Deck's
   `28de:1205` are left out by the EXCEPT. Clones are published by seat
   (`reserve` keeps free seats' devices standing), so Moonlight's controller
   N is player N. `--no-multi-controller` on a handheld Deck stays. On the
   way back to the picker the identity goes back to `mirror`. Before any
   code: confirm which identity the picker's clones wear today
   (`stream_hide_clones` assumes 360 ids).
3. **The host has no overlay.** A stream session (`GOTG_STREAM_SESSION` set)
   starts the game's killswitch `--no-overlay`: no painter, no join bar, no
   menu, no walk, no chord. It stays for what the stream relies on: SIGUSR1
   Exit ends the game and the saves push (`stream_game_close`).
4. **The host's danstick seats without asking.** Sunshine's pads are
   `autobound` Xbox pads that already carry the client's mapping. The host
   seats each new pad on arrival, in the lowest free seat, with no hold and no
   walk, so Moonlight's controller N is player N. Host-side walks are never
   used. Whether `seating` with `hold: 0` (or a press) is enough is checked
   first. If not, it becomes a danstick issue (an `auto` seating: seat on
   arrival) and a pin bump.
5. **The host's picker is left alone.** On the cluster ("GOTG" app) the
   host's picker still uses its own overlay to pick a game. This card covers
   the per-game stream (`gotg stream game`), where the client's picker made
   the choice.

## Tests

- `tests/ui`: the stream path no longer calls `stop_own_daemon`.
- bats (`stream.bats`): Moonlight's env carries the EXCEPT list rather than
  the ignore list. `stream_game_play` starts the killswitch `--no-overlay` and
  never sends `seating` with a hold.
- Rust: the killswitch in a stream session opens no painter and starts no walk
  (pure model test where the decision lives).
- `nix run .#controllers-cluster -- -k stream`: needed because this touches
  `danstick.py` use and the killswitch's seating.
- The usual: unit suites, ruff, shellcheck, client-tests, rust checks.

## QA (owner, on the Deck and desktop)

Stream one 1P and one 2P game from the Deck to the desktop host, for example
`gotg stream play` on an N64 multiplayer game (Mario Kart 64). Bind a button
differently in the client's overlay first. Then check: the rebound button
works on the host; no bar or walk shows on the host's picture; a second pad
held in the client's overlay joins as player 2; Exit from the client's
overlay ends the host game and pushes the saves.
