# What a launcher tells GOTG's window (GOTG_STARTING, gotg_ui/starting.py);
# embedded by lib.nix, a no-op with no picker waiting.

gotg_starting_say() {
  [[ "${GOTG_STARTING:-}" == /* && -d "${GOTG_STARTING%/*}" ]] || return 0
  printf '%s\n' "$1" >"$GOTG_STARTING" 2>/dev/null || true
}

# gotg_preparing <what setup is doing>: shown under "Starting <title>".
gotg_preparing() {
  gotg_starting_say "preparing $*"
}

# Written by the launcher itself, just before the game, for an environment
# with firstRunSetup: the client's own `started` would come before the setup.
gotg_started() {
  gotg_starting_say started
}

# Setup output shaped "[3/7] Extracting ..." / "  compiling 10% ..." (WWHD's
# setup.py): every line to stderr, each step and percent to the window.
gotg_setup_steps() {
  local line step=""
  while IFS= read -r line || [[ -n "$line" ]]; do
    printf '%s\n' "$line" >&2
    if [[ "$line" =~ ^\[[0-9]+/[0-9]+\]\ (.+)$ ]]; then
      # "Compiling the game code (the longest step: several minutes)" -> "Compiling the game code".
      step="${BASH_REMATCH[1]}"
      step="${step%% (*}"
      step="${step%% ...*}"
      step="${step%%  *}"
      gotg_preparing "$step"
    elif [[ -n "$step" && "$line" =~ ^\ \ [A-Za-z][A-Za-z\ ]*\ ([0-9]{1,3})%(\ |$) ]]; then
      gotg_preparing "$step ${BASH_REMATCH[1]}%"
    fi
  done
}
