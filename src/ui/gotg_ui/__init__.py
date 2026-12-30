"""gotg-ui, the picker."""

import os as _os

# As for every game: under HIDAPI SDL takes a Deck's or Steam Controller's hidraw, which danstick needs.
# Steam's ignore lists stay, so a pad Steam Input mirrors is not heard twice.
_os.environ.setdefault("SDL_JOYSTICK_HIDAPI", "0")

# Left by an older picker this one restarted from: games would skip asking for their own daemon.
for _stale in ("DANSTICK_SKIP_DAEMON_CHECK", "DANSTICK_FOLLOW"):
    _os.environ.pop(_stale, None)
