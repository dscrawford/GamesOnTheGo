# The overlay over a game

`gotg-killswitch` runs beside every game, on danstick's socket. Pads are
republished via `/dev/uinput`, seated by holding a button, and bound before
the emulator starts: ares (`settings.bml`), Dolphin (`GCPadNew.ini`), Ryujinx
(`Config.json`), Cemu (`controllerProfiles/*.xml`). Motion goes over DSU
(`127.0.0.1:26760`, slot = player − 1); `DANSTICK_DSU_PORT=0` turns it off.

## Seats

Every session starts with nobody seated, picker and game alike. Pick a
controller up, hold a button for a second and a half (`theme.timeouts.pair_hold`),
and the bar at the top fills in your colour: you are player one, the next to
hold is player two, and that is the numbering every game is bound against. A
controller danstick has no buttons for gets them walked right there, over the
game. A pad that goes away (switched off, a flat battery) gives up its seat and
gets it back on return.

## The menu: L + R + Select, held half a second

Comes down for that player alone. It is the only chord: the game is stopped
from the menu's Exit. Nothing inside it is held: the d-pad moves, A opens, B
closes or steps back.

At the top, the seats, in player order:

| On a seat | Does |
|---|---|
| A | rebind that controller: danstick walks its buttons again, lighting each as it is pressed |
| L / R | carry it one seat left or right, swapping with whoever is there |
| X | take it out of its seat |
| Y | its game port off or on |
| Start | its Configure screen: every control beside what that pad has bound to it |

Under them, tiles three to a row, with a box saying what the lit one does;
the game's controller is drawn below, and every press puts the presser's icon
beside the button it hit:

| Tile | Does |
|---|---|
| Change bindings | the cursor goes onto the controller: A on the whole of it walks every button, moved onto one button A walks it alone, Y adds a second input, X resets; B goes back up |
| Try buttons | your presses are only yours to try until any one button is held for a second |
| Load a save (games with saves of their own) | A on one asks, A again loads it: the game restarts on it with every seat kept |
| Save states (ares, Dolphin) | the emulator's slots and when each was written; A saves into the one chosen, Y loads it. The overlay presses the emulator's own hotkey on a keyboard it makes through `/dev/uinput` (ares: F5/F7, bound at launch; Dolphin: Shift+F*n* / F*n*, its defaults). States never sync: they are tied to the emulator that wrote them |
| a settings section (Video, Stream) | its rows: left/right change, A applies |
| Back to GOTG (a game the picker started) | asks, and A again stops the game, pushes its saves and brings the picker back |
| **Exit** | asks, and A again stops the game and pushes its saves |

While it is open, danstick holds that pad back from the game.
`GOTG_KILLSWITCH=0` turns the overlay off, and `GOTG_KILLSWITCH_OVERLAY=0` its
drawing -- with no drawing there is no menu, so no way out from a pad.

## The ports' own menus

In the libultraship ports (Paper Mario, Ocarina of Time, Majora's Mask, Smash)
**Select** opens the port's own menu -- settings, enhancements, controller
screen -- which they ship with that turned off. The launch leaves them full
screen at the screen's own resolution, the frame rate matched to its refresh
(Smash has no interpolation to match) and 4x MSAA, as defaults: anything
changed in the port's menu stays changed.

## The picker's half

Only pads danstick has published move the picker; the keyboard takes a seat
too (hold `Space`), and a controller that is also a keyboard (a Steam
Controller in lizard mode, a Bluetooth Xbox pad's extra collections) is held
quiet at the kernel while the picker runs. The requirement is tested against
a real daemon and real kernel devices:

```bash
nix run github:dscrawford/GamesOnTheGo#test-controllers   # from a checkout (or GOTG_DEV_ROOT=<one>); /dev/uinput writable, no danstick daemon up
```

The plan and its decisions: [controllers-usability.md](controllers-usability.md).
