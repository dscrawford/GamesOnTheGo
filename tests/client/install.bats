#!/usr/bin/env bats
# The installer's decisions, without it installing anything.
#
# It is sourced rather than run: every step is a function and only the last
# line does anything, so the machine it thinks it is on, the password it knows
# it needs and the work it knows it can skip are all answerable here. What
# cannot be tested without a Steam Deck is the part that hands over /nix, and
# that is exactly the part that must never run by accident — so nothing here
# calls it.

bats_require_minimum_version 1.5.0

load helper

setup() {
  INSTALLER="${BATS_TEST_DIRNAME}/../../install.sh"
  [ -f "$INSTALLER" ] || INSTALLER="$(command -v gotg-install)"
  TMP="$BATS_TEST_TMPDIR"
  export GOTG_INSTALL_LIB=1
  export GOTG_OS_RELEASE="$TMP/os-release"
  export GOTG_UDEV_PATH="$TMP/99-gotg-uinput.rules"
  export GOTG_UHID="$TMP/no-such-uhid"
  export GOTG_UHID_UDEV_PATH="$TMP/99-gotg-uhid.rules"
  export XDG_CONFIG_HOME="$TMP/config"
  export GOTG_STATE_DIR="$TMP/state" GOTG_CONFIG_DIR="$TMP/config/gotg"
  export GOTG_INHIBIT_BIN="$TMP/no-inhibit"
  # The machine running the tests is not the one being asked about.
  export GOTG_OSTREE_BOOTED="$TMP/no-ostree-booted" GOTG_SYSTEMD_DIR="$TMP/systemd"
  export GOTG_FLATPAK_BIN="$TMP/no-flatpak"
  export GOTG_NIX_DIR="$TMP" GOTG_PREPARE_ROOT="$TMP/prepare-root.conf"
  unset GOTG_AWAKE GOTG_YES
}

steamos() { printf 'ID=steamos\nID_LIKE=arch\nNAME="SteamOS"\n' >"$GOTG_OS_RELEASE"; }
other_linux() { printf 'ID=ubuntu\nID_LIKE=debian\nNAME="Ubuntu"\n' >"$GOTG_OS_RELEASE"; }
bazzite() { printf 'NAME="Bazzite"\nID=bazzite\nID_LIKE="fedora"\nVARIANT_ID=bazzite-deck\nPRETTY_NAME="Bazzite 43"\n' >"$GOTG_OS_RELEASE"; }
fedora_workstation() { printf 'ID=fedora\nVARIANT_ID=workstation\nPRETTY_NAME="Fedora Linux 43 (Workstation Edition)"\n' >"$GOTG_OS_RELEASE"; }

load_installer() {
  # shellcheck disable=SC1090
  source "$INSTALLER"
}

@test "it is a shell script, not an AppImage or a Flatpak" {
  # The thing being installed is Nix. Recorded as a test because it is the
  # first question anybody asks of an installer, and the answer is a decision.
  # The shebang's path is whatever packaged it -- the point is that there is
  # one, and that it names a shell.
  run head -1 "$INSTALLER"
  [[ "$output" == "#!"*"bash" ]]
  run file --mime-type -b "$INSTALLER"
  [[ "$output" == text/* ]]
}

@test "SteamOS is recognised by its os-release, not its hostname" {
  steamos
  load_installer
  run is_steamos
  [ "$status" -eq 0 ]
}

@test "a desktop with a deck user is not SteamOS" {
  other_linux
  load_installer
  run is_steamos
  [ "$status" -ne 0 ]
}

@test "a machine with no os-release at all is not SteamOS" {
  rm -f "$GOTG_OS_RELEASE"
  load_installer
  run is_steamos
  [ "$status" -ne 0 ]
}

@test "flakes are turned on, and only once" {
  other_linux
  load_installer
  stub_nix  # the real one on this machine may have flakes on system-wide
  run ensure_flakes
  [ "$status" -eq 0 ]
  grep -q "experimental-features = nix-command flakes" "$XDG_CONFIG_HOME/nix/nix.conf"

  # Again: the file must not grow a second copy.
  run ensure_flakes
  [ "$status" -eq 0 ]
  [ "$(grep -c "experimental-features" "$XDG_CONFIG_HOME/nix/nix.conf")" -eq 1 ]
  [[ "$output" == *"already done"* ]]
}

@test "an existing flakes line is left alone" {
  other_linux
  load_installer
  mkdir -p "$XDG_CONFIG_HOME/nix"
  printf 'experimental-features = nix-command flakes repl-flake\n' >"$XDG_CONFIG_HOME/nix/nix.conf"
  run ensure_flakes
  [ "$status" -eq 0 ]
  grep -q "repl-flake" "$XDG_CONFIG_HOME/nix/nix.conf"
}

@test "a commented-out flakes line does not count as on" {
  other_linux
  load_installer
  stub_nix  # the real one on this machine may have flakes on system-wide
  mkdir -p "$XDG_CONFIG_HOME/nix"
  printf '# experimental-features = nix-command flakes\n' >"$XDG_CONFIG_HOME/nix/nix.conf"
  run ensure_flakes
  [ "$status" -eq 0 ]
  [ "$(grep -cE '^experimental-features' "$XDG_CONFIG_HOME/nix/nix.conf")" -eq 1 ]
}

@test "a Deck with no password is told to set one, rather than shown a sudo error" {
  # `deck` ships with no password, so sudo cannot prompt and fails with a
  # message about the terminal that explains nothing.
  steamos
  load_installer
  sudo() { return 1; }
  passwd() { printf '%s NP 01/01/2024 0 99999 7 -1\n' "$USER"; }
  export -f sudo passwd 2>/dev/null || true
  run need_sudo
  [ "$status" -ne 0 ]
  [[ "$output" == *"passwd"* ]]
  [[ "$output" == *"no password"* ]]
}

@test "the udev rule names uinput and hands it to whoever is at the seat" {
  other_linux
  load_installer
  [[ "$UDEV_RULE" == *'KERNEL=="uinput"'* ]]
  [[ "$UDEV_RULE" == *'uaccess'* ]]
}

@test "a writable uinput means there is nothing to do, whatever uhid is" {
  other_linux
  # Where a machine already allows it, no password is asked to change nothing.
  export GOTG_UINPUT="$TMP/uinput"
  : >"$GOTG_UINPUT"
  load_installer
  stub_side_effects
  run ensure_uinput
  [ "$status" -eq 0 ]
  [[ "$output" == *"already done"* ]]
  [ ! -s "$SIDE" ]
}

@test "the uhid rule hands /dev/uhid to whoever is at the seat, as uinput's does" {
  other_linux
  load_installer
  [[ "$UHID_RULE" == *'KERNEL=="uhid"'* ]]
  [ "${UHID_RULE//uhid/uinput}" = "$UDEV_RULE" ]
}

@test "a machine with the uinput rule and sudo to hand gets the uhid rule in a file of its own" {
  # The desktop: /dev/uinput writable for months, and Sunshine refused /dev/uhid.
  other_linux
  export GOTG_UINPUT="$TMP/uinput"
  : >"$GOTG_UINPUT"
  load_installer
  printf '%s\n' "$UDEV_RULE" >"$GOTG_UDEV_PATH"
  stub_side_effects
  sudo() {
    printf 'sudo %s\n' "$*" >>"$SIDE"
    [[ "$1" != tee ]] || cat >"$TMP/written"
  }
  run ensure_uhid
  [ "$status" -eq 0 ]
  grep -qx "sudo tee $GOTG_UHID_UDEV_PATH" "$SIDE"
  [ "$(cat "$TMP/written")" = "$UHID_RULE" ]
  grep -qx "sudo udevadm trigger --subsystem-match=misc --sysname-match=uhid" "$SIDE"
  grep -qx "sudo modprobe -q uhid" "$SIDE"
  [ "$(cat "$GOTG_UDEV_PATH")" = "$UDEV_RULE" ]
}


@test "the flake it installs from can be pointed somewhere else" {
  other_linux
  GOTG_FLAKE_REF="git+file:///somewhere/else" load_installer
  [ "$FLAKE" = "git+file:///somewhere/else" ]
}

@test "sourcing it installs nothing" {
  # The guard that makes every test above safe. If this ever fails, the rest
  # of this file is running an installer on somebody's machine.
  steamos
  run load_installer
  [ "$status" -eq 0 ]
  [ ! -e "$GOTG_UDEV_PATH" ]
  [ ! -e "$XDG_CONFIG_HOME/nix/nix.conf" ]
}

# --- installing GOTG itself ----------------------------------------------------
#
# Nothing goes in a profile: a library is made (or the one here followed to
# the newest), `#update` builds from it, and the profile entries an older
# install left are taken out. A stand-in `nix` answers `profile list --json`
# from $NIX_HAVE and records every call, so each case is a machine in a known
# state and nothing really installs.

stub_nix() {
  NIX_CALLS="$TMP/nix-calls"
  : >"$NIX_CALLS"
  nix() {
    printf '%s\n' "$*" >>"$NIX_CALLS"
    case "$*" in
      "profile list --json")
        local elements="" name
        for name in ${NIX_HAVE:-}; do
          elements+="${elements:+,}\"$name\":{}"
        done
        printf '{"version":3,"elements":{%s}}\n' "$elements"
        ;;
      "config show experimental-features") printf '%s\n' "${NIX_FEATURES:-}" ;;
      "--version") printf 'nix (Nix) %s\n' "${NIX_VERSION:-2.30.0}" ;;
      "flake new "*)
        # The template, as far as the server goes: named twice.
        mkdir -p "$3"
        printf 'url = "file+https://gotg.dcraw.net/catalog";\nserver = "https://gotg.dcraw.net";\n' >"$3/flake.nix"
        ;;
    esac
    return 0
  }
}

@test "flakes turned on system-wide are not written into the user's file too" {
  # The Deck again: a daemon install with flakes in /etc/nix/nix.conf.
  other_linux
  load_installer
  stub_nix
  NIX_FEATURES="nix-command flakes" run ensure_flakes
  [ "$status" -eq 0 ]
  [[ "$output" == *"already done"* ]]
  [ ! -e "$XDG_CONFIG_HOME/nix/nix.conf" ]
}

@test "a dry run writes no nix.conf" {
  other_linux
  load_installer
  stub_nix
  DRY_RUN=1 NIX_FEATURES="nix-command" run ensure_flakes
  [ "$status" -eq 0 ]
  [ ! -e "$XDG_CONFIG_HOME/nix/nix.conf" ]
}

# Records what would have touched the machine, instead of touching it.
stub_side_effects() {
  SIDE="$TMP/side-effects"
  : >"$SIDE"
  sudo() { printf 'sudo %s\n' "$*" >>"$SIDE"; }
  curl() { printf 'curl %s\n' "$*" >>"$SIDE"; }
  pgrep() { return 1; }
  # The launcher the library builds, standing in: it records what it is asked.
  mkdir -p "$GOTG_STATE_DIR/app/bin"
  printf '#!%s\nprintf "gotg %%s\\n" "$*" >>%q\n' "$(command -v bash)" "$SIDE" >"$GOTG_STATE_DIR/app/bin/gotg"
  chmod +x "$GOTG_STATE_DIR/app/bin/gotg"
}

@test "a dry run installs no Nix" {
  other_linux
  load_installer
  stub_side_effects
  DRY_RUN=1 run install_nix_generic
  [ "$status" -eq 0 ]
  [ ! -s "$SIDE" ]
  [[ "$output" == *"would run:"* ]]
}

@test "a dry run on a machine without Nix goes on to the next step" {
  # Nothing was installed, so there is no Nix for it to find.
  other_linux
  load_installer
  stub_side_effects
  have_nix() { return 1; }
  use_nix() { return 1; }
  DRY_RUN=1 run ensure_nix
  [ "$status" -eq 0 ]
  [ ! -s "$SIDE" ]
}

@test "a dry run hands over no /nix on a Deck" {
  steamos
  load_installer
  stub_side_effects
  DRY_RUN=1 run install_nix_steamos
  [ ! -s "$SIDE" ]
}

@test "a dry run writes no udev rule" {
  other_linux
  export GOTG_UINPUT="$TMP/no-such-uinput"
  load_installer
  stub_side_effects
  DRY_RUN=1 run ensure_uinput
  [ "$status" -eq 0 ]
  [ ! -s "$SIDE" ]
  [ ! -e "$GOTG_UDEV_PATH" ]
  [[ "$output" == *"would run:"* ]]
  [[ "$output" == *"would run: write $UDEV_RULE to $GOTG_UDEV_PATH"* ]]
}

@test "a dry run adds no Steam shortcut" {
  other_linux
  load_installer
  stub_side_effects
  DRY_RUN=1 run add_to_steam
  [ "$status" -eq 0 ]
  [ ! -s "$SIDE" ]
  [[ "$output" == *"would run: $GOTG_STATE_DIR/app/bin/gotg steam picker"* ]]
}

@test "a failed rule on SteamOS still puts the system partition back to read-only" {
  steamos
  export GOTG_UINPUT="$TMP/no-such-uinput"
  load_installer
  stub_side_effects
  steamos-readonly() { printf 'enabled\n'; }
  # Password already cached, and the write itself refused.
  sudo() {
    printf 'sudo %s\n' "$*" >>"$SIDE"
    [[ "$1" != tee ]]
  }
  run ensure_uinput
  [ "$status" -ne 0 ]
  grep -qx "sudo steamos-readonly disable" "$SIDE"
  grep -qx "sudo steamos-readonly enable" "$SIDE"
}

@test "an exported DRY_RUN from something else does not turn the install into a dry run" {
  other_linux
  export DRY_RUN=1
  load_installer
  [ "$DRY_RUN" = "0" ]
}

# --- how old a Nix this can work with -----------------------------------------
#
# `nix profile add` and upgrading by name both arrived in 2.30. An older Nix
# is told so, rather than handed commands it does not know and a profile
# listing this cannot read.

@test "a Nix older than 2.30 is told to upgrade, not fed commands it lacks" {
  other_linux
  load_installer
  stub_nix
  NIX_VERSION="2.18.1" run check_nix_version
  [ "$status" -ne 0 ]
  [[ "$output" == *"2.18.1"* ]]
  [[ "$output" == *"upgrade-nix"* ]]
}

@test "a new enough Nix passes the version check quietly" {
  other_linux
  load_installer
  stub_nix
  NIX_VERSION="2.35.1" run check_nix_version
  [ "$status" -eq 0 ]
  NIX_VERSION="2.30.0" run check_nix_version
  [ "$status" -eq 0 ]
}

@test "a Nix whose version cannot be read is not turned away" {
  other_linux
  load_installer
  nix() { printf 'nix (Determinate Nix) something-odd\n'; }
  run check_nix_version
  [ "$status" -eq 0 ]
}

# --- main's own arguments ------------------------------------------------------
#
# Never reached by sourcing, but still defined, so it is called here with its
# steps replaced by nothing.

stub_steps() {
  ensure_nix() { :; }
  ensure_flakes() { :; }
  install_gotg() { :; }
  ensure_uinput() { :; }
  add_to_steam() { :; }
}

@test "-n is --dry-run, and the steps see it" {
  other_linux
  load_installer
  stub_steps
  ensure_nix() { printf 'ensure_nix DRY_RUN=%s\n' "$DRY_RUN"; }
  run main -n
  [ "$status" -eq 0 ]
  [[ "$output" == *"ensure_nix DRY_RUN=1"* ]]
  [[ "$output" == *"Dry run done"* ]]
}

@test "--help prints usage and runs no step" {
  other_linux
  load_installer
  ensure_nix() { echo "SHOULD NOT RUN"; }
  run main --dry-run --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"usage: install.sh"* ]]
  [[ "$output" != *"SHOULD NOT RUN"* ]]
}

@test "an unknown option dies before touching anything" {
  other_linux
  load_installer
  ensure_nix() { echo "SHOULD NOT RUN"; }
  run main --bogus
  [ "$status" -eq 1 ]
  [[ "$output" == *"unknown option: --bogus"* ]]
  [[ "$output" != *"SHOULD NOT RUN"* ]]
}

# --- the udev rule's other branches --------------------------------------------

@test "a rule already on disk but not yet live says reboot and asks for nothing" {
  other_linux
  export GOTG_UINPUT="$TMP/no-such-uinput"
  load_installer
  printf '%s\n' "$UDEV_RULE" >"$GOTG_UDEV_PATH"
  stub_side_effects
  run ensure_uinput
  [ "$status" -eq 0 ]
  [[ "$output" == *"reboot"* ]]
  [ ! -s "$SIDE" ]
}

@test "a dry run on a locked Deck unlocks and relocks only on paper" {
  steamos
  export GOTG_UINPUT="$TMP/no-such-uinput"
  load_installer
  stub_side_effects
  steamos-readonly() { printf 'enabled\n'; }
  DRY_RUN=1 run ensure_uinput
  [ "$status" -eq 0 ]
  [ ! -s "$SIDE" ]
  [[ "$output" == *"would run: sudo steamos-readonly disable"* ]]
  [[ "$output" == *"would run: sudo steamos-readonly enable"* ]]
}

@test "a refused rule write on a desktop is an error, not a silent Done" {
  other_linux
  export GOTG_UINPUT="$TMP/no-such-uinput"
  load_installer
  stub_side_effects
  sudo() { [[ "$1" != tee ]]; }
  run ensure_uinput
  [ "$status" -ne 0 ]
  [[ "$output" == *"could not write"* ]]
}

@test "GOTG_DRY_RUN in the environment is honoured" {
  other_linux
  export GOTG_DRY_RUN=1
  load_installer
  [ "$DRY_RUN" = "1" ]
}

# --- the Steam shortcut, with Steam open ----------------------------------------
#
# Steam rewrites its shortcut file when it exits and reads it once at start,
# so the picker can only be added while Steam is closed. The usual Deck has
# Steam open in Desktop Mode, and the installer used to say "queued" and
# queue nothing: GOTG never reached the library.

# A Steam that is open, as a script rather than a function: the relaunch goes
# through setsid, which runs a program, and a function would be a real Steam.
steam_open() {
  export STEAM_STATE="$TMP/steam-state"
  printf 'running\n' >"$STEAM_STATE"
  pgrep() { [[ "$*" == *steam* ]] && [[ "$(cat "$STEAM_STATE")" == running ]]; }
  export GOTG_STEAM_BIN="$TMP/bin/steam"
  mkdir -p "$TMP/bin"
  cat >"$GOTG_STEAM_BIN" <<EOF
#!$(command -v bash)
printf 'steam%s\n' "\${*:+ \$*}" >>"$SIDE"
[[ "\${1:-}" == -shutdown ]] && printf 'closed\n' >"$STEAM_STATE"
exit 0
EOF
  chmod +x "$GOTG_STEAM_BIN"
  STEAM_BIN="$GOTG_STEAM_BIN"
}

@test "with Steam open and a person to ask, Steam is closed, the picker added, Steam started again" {
  other_linux
  load_installer
  stub_side_effects
  steam_open
  confirm() { return 0; }
  STEAM_WAIT=5 run add_to_steam
  [ "$status" -eq 0 ]
  # The relaunch is detached, so give it a moment to be recorded.
  wait_for 2 grep -qx "steam" "$SIDE" || true
  [ "$(grep -E '^(steam|gotg)' "$SIDE" | tr '\n' ';')" = "steam -shutdown;gotg steam picker;steam;" ]
}

@test "with Steam open and no answer, the shortcut is queued and the way to apply it said" {
  other_linux
  load_installer
  stub_side_effects
  steam_open
  confirm() { return 1; }
  run add_to_steam
  [ "$status" -eq 0 ]
  grep -qx "gotg steam picker" "$SIDE"
  ! grep -q "steam -shutdown" "$SIDE"
  [[ "$output" == *"queued"* ]]
  [[ "$output" == *"gotg steam picker"* ]]
}

@test "with Steam closed the picker is simply added" {
  other_linux
  load_installer
  stub_side_effects
  run add_to_steam
  [ "$status" -eq 0 ]
  [ "$(grep -E '^(steam|gotg)' "$SIDE" | tr '\n' ';')" = "gotg steam picker;" ]
}

@test "a Steam that will not close in time is not waited on for ever" {
  other_linux
  load_installer
  stub_side_effects
  steam_open
  confirm() { return 0; }
  printf '#!%s\nprintf "steam %%s\\n" "$*" >>"%s"\nexit 0\n' "$(command -v bash)" "$SIDE" >"$GOTG_STEAM_BIN"  # never actually closes
  STEAM_WAIT=1 run add_to_steam
  [ "$status" -eq 0 ]
  [[ "$output" == *"did not close"* ]]
  grep -qx "gotg steam picker" "$SIDE"
}

@test "a dry run with Steam open says what it would do to Steam and does nothing" {
  other_linux
  load_installer
  stub_side_effects
  steam_open
  have_terminal() { return 0; }
  DRY_RUN=1 run add_to_steam
  [ "$status" -eq 0 ]
  [[ "$output" == *"would run: $GOTG_STEAM_BIN -shutdown"* ]]
  [[ "$output" == *"would run: $GOTG_STATE_DIR/app/bin/gotg steam picker"* ]]
  [[ "$output" == *"would run: $GOTG_STEAM_BIN"* ]]
  [ ! -s "$SIDE" ]
}

@test "a dry run with Steam open and nobody to ask says the shortcut would be queued, as the real run does" {
  # It said Steam would be closed and started again; run without a terminal
  # the real installer queued the shortcut and left Steam alone.
  other_linux
  load_installer
  stub_side_effects
  steam_open
  have_terminal() { return 1; }
  DRY_RUN=1 run add_to_steam
  [ "$status" -eq 0 ]
  [[ "$output" == *"queued"* ]]
  [[ "$output" == *"would run: $GOTG_STATE_DIR/app/bin/gotg steam picker"* ]]
  [[ "$output" != *"-shutdown"* ]]
  [ ! -s "$SIDE" ]
}

@test "the question about closing Steam is actually put on the terminal" {
  # It was not, and the shape of the bug was a hang: `read -p` writes its
  # prompt to stderr, the redirection hiding "no /dev/tty" hid the prompt
  # with it, and the installer sat waiting for an answer to a question
  # nobody had been asked. A terminal is needed to catch that, so this runs
  # the thing under a pty rather than calling it directly.
  load_installer
  run script -qec \
    "bash -c 'GOTG_INSTALL_LIB=1 . $INSTALLER; \
      printf y | confirm \"Close Steam now?\"'" /dev/null
  [[ "$output" == *"Close Steam now?"* ]]
  [[ "$output" == *"[Y/n]"* ]]
}

@test "with no terminal to ask, the answer is no and nothing is said about it" {
  load_installer
  # setsid detaches from the controlling terminal, which is the machine this
  # has to answer for: a service, a Steam-launched shell, anything piped.
  run setsid bash -c \
    "GOTG_INSTALL_LIB=1 . $INSTALLER; \
     confirm 'Close Steam now?' && echo YES || echo NO" </dev/null
  [[ "$output" == *"NO"* ]]
  [[ "$output" != *"No such device"* ]]
}


@test "a fresh machine gets a library from the template, built, and gotg is told where" {
  other_linux
  export GOTG_LIBRARY_DIR="$TMP/library"
  load_installer
  stub_nix
  stub_side_effects
  NIX_HAVE="" run install_gotg
  [ "$status" -eq 0 ]
  grep -qx "flake new $TMP/library -t $FLAKE#library" "$NIX_CALLS"
  grep -qx "run $TMP/library#update" "$NIX_CALLS"
  grep -qx "gotg library $TMP/library" "$SIDE"
  ! grep -q "profile" "$NIX_CALLS" || ! grep -q "profile add\|profile upgrade" "$NIX_CALLS"
}

@test "a library already here follows this repository, and is rebuilt: that is the upgrade" {
  other_linux
  export GOTG_LIBRARY_DIR="$TMP/library"
  load_installer
  stub_nix
  stub_side_effects
  mkdir -p "$TMP/library"
  : >"$TMP/library/flake.nix"
  run install_gotg
  [ "$status" -eq 0 ]
  ! grep -q "flake new" "$NIX_CALLS"
  grep -qx "flake update gotg --flake $TMP/library" "$NIX_CALLS"
  grep -qx "run $TMP/library#update" "$NIX_CALLS"
}

@test "a library gotg was pointed at elsewhere is the one used" {
  other_linux
  export GOTG_LIBRARY_DIR="$TMP/library"
  load_installer
  stub_nix
  stub_side_effects
  mkdir -p "$TMP/mine" "$GOTG_CONFIG_DIR"
  : >"$TMP/mine/flake.nix"
  printf '{"library": "%s", "other": 1}\n' "$TMP/mine" >"$GOTG_CONFIG_DIR/config.json"
  run install_gotg
  [ "$status" -eq 0 ]
  grep -qx "flake update gotg --flake $TMP/mine" "$NIX_CALLS"
  grep -qx "run $TMP/mine#update" "$NIX_CALLS"
  ! grep -q "flake new" "$NIX_CALLS"
  [ ! -e "$TMP/library" ]
}

@test "gotg and gotg-ui from an older install are taken out of the profile, and only those" {
  # Left there, they sit on PATH ahead of what the library builds.
  other_linux
  export GOTG_LIBRARY_DIR="$TMP/library"
  load_installer
  stub_nix
  stub_side_effects
  NIX_HAVE="gotg gotg-ui" run install_gotg
  [ "$status" -eq 0 ]
  grep -qx "profile remove gotg gotg-ui" "$NIX_CALLS"
  : >"$NIX_CALLS"
  NIX_HAVE="gotg-ui" run install_gotg
  grep -qx "profile remove gotg-ui" "$NIX_CALLS"
  : >"$NIX_CALLS"
  NIX_HAVE="" run install_gotg
  ! grep -q "profile remove" "$NIX_CALLS"
}

@test "a nix that cannot list a profile is treated as an empty one" {
  other_linux
  export GOTG_LIBRARY_DIR="$TMP/library"
  load_installer
  stub_side_effects
  nix() { [[ "$*" == "profile list --json" ]] && return 1; return 0; }
  run install_gotg
  [ "$status" -eq 0 ]
}

@test "a dry run makes no library, builds nothing, and says what it would do" {
  other_linux
  export GOTG_LIBRARY_DIR="$TMP/library"
  load_installer
  stub_nix
  stub_side_effects
  DRY_RUN=1 NIX_HAVE="gotg gotg-ui" run install_gotg
  [ "$status" -eq 0 ]
  ! grep -q "flake new\|run \|profile remove" "$NIX_CALLS"
  [ ! -e "$TMP/library" ]
  [[ "$output" == *"would run: nix flake new $TMP/library"* ]]
  [[ "$output" == *"would run: nix run $TMP/library#update"* ]]
  [[ "$output" == *"would run: nix profile remove gotg gotg-ui"* ]]
}

@test "the done message points at the library's apps, not at a command" {
  other_linux
  export GOTG_LIBRARY_DIR="$TMP/library"
  load_installer
  stub_steps
  run main
  [ "$status" -eq 0 ]
  [[ "$output" == *"nix run gotg#ui"* ]]
  [[ "$output" == *"nix run gotg#login"* ]]
  [[ "$output" == *"gotg names $TMP/library"* ]]
  [[ "$output" != *"gotg-ui "* ]]
}

@test "the library is of the template's server unless another is given" {
  other_linux
  export GOTG_LIBRARY_DIR="$TMP/library"
  load_installer
  stub_nix
  stub_side_effects
  run install_gotg
  [ "$status" -eq 0 ]
  grep -qx 'server = "https://gotg.dcraw.net";' "$TMP/library/flake.nix"
}

@test "--server is written into the new library, catalog url and all" {
  other_linux
  export GOTG_LIBRARY_DIR="$TMP/library"
  load_installer
  stub_nix
  stub_side_effects
  SERVER="https://games.example.org/" run install_gotg
  [ "$status" -eq 0 ]
  grep -qx 'server = "https://games.example.org";' "$TMP/library/flake.nix"
  grep -qx 'url = "file+https://games.example.org/catalog";' "$TMP/library/flake.nix"
  ! grep -q "dcraw" "$TMP/library/flake.nix"
}

@test "GOTG_SERVER and --server both set it; a library already here is left as it is" {
  other_linux
  export GOTG_LIBRARY_DIR="$TMP/library" GOTG_SERVER="https://games.example.org"
  load_installer
  [ "$SERVER" = "https://games.example.org" ]
  stub_steps
  run main --server https://other.example.org --dry-run
  [ "$status" -eq 0 ]
  stub_nix
  stub_side_effects
  mkdir -p "$TMP/library"
  printf 'server = "https://mine.example.org";\n' >"$TMP/library/flake.nix"
  run install_gotg
  [ "$status" -eq 0 ]
  grep -qx 'server = "https://mine.example.org";' "$TMP/library/flake.nix"
}

@test "a dry run says the server it would write, and writes nothing" {
  other_linux
  export GOTG_LIBRARY_DIR="$TMP/library"
  load_installer
  stub_nix
  stub_side_effects
  DRY_RUN=1 SERVER="https://games.example.org" run install_gotg
  [ "$status" -eq 0 ]
  [[ "$output" == *"would run: replace https://gotg.dcraw.net with https://games.example.org"* ]]
  [ ! -e "$TMP/library" ]
}

# --- the login, before the library is read -----------------------------------
#
# The catalog is a flake input Nix fetches with the token as a netrc
# password: a library built before a login was a 401 in nix's own words.

@test "a machine not logged in is signed in first, to the library's server" {
  other_linux
  export GOTG_LIBRARY_DIR="$TMP/library"
  load_installer
  stub_nix
  stub_side_effects
  run install_gotg
  [ "$status" -eq 0 ]
  grep -qx "run $FLAKE#login -- --server https://gotg.dcraw.net" "$NIX_CALLS"
  [ "$(grep -n "login\|#update" "$NIX_CALLS" | head -n1 | cut -d: -f2-)" = "run $FLAKE#login -- --server https://gotg.dcraw.net" ]
}

@test "an invite link is the login" {
  other_linux
  export GOTG_LIBRARY_DIR="$TMP/library"
  load_installer
  stub_nix
  stub_side_effects
  CLAIM="https://gotg.example/claim/gotgi_x" run install_gotg
  [ "$status" -eq 0 ]
  grep -qx "run $FLAKE#login -- --claim https://gotg.example/claim/gotgi_x" "$NIX_CALLS"
  ! grep -q -- "--server" "$NIX_CALLS"
}

@test "an invite link with a machine name passes it to the login" {
  other_linux
  export GOTG_LIBRARY_DIR="$TMP/library"
  load_installer
  stub_nix
  stub_side_effects
  CLAIM="https://gotg.example/claim/gotgi_x" MACHINE=deck run install_gotg
  [ "$status" -eq 0 ]
  grep -qx "run $FLAKE#login -- --claim https://gotg.example/claim/gotgi_x --machine deck" "$NIX_CALLS"
}

@test "--machine reaches the login from the command line" {
  other_linux
  export GOTG_LIBRARY_DIR="$TMP/library"
  load_installer
  stub_steps
  install_gotg() { printf 'MACHINE=%s\n' "$MACHINE"; }
  run main --dry-run --claim https://gotg.example/claim/gotgi_y --machine deck
  [ "$status" -eq 0 ]
  [[ "$output" == *"MACHINE=deck"* ]]
}

@test "a netrc already here is a login already done" {
  other_linux
  export GOTG_LIBRARY_DIR="$TMP/library"
  load_installer
  stub_nix
  stub_side_effects
  mkdir -p "$GOTG_CONFIG_DIR"
  printf 'machine gotg.dcraw.net login gotg password x\n' >"$GOTG_CONFIG_DIR/netrc"
  run install_gotg
  [ "$status" -eq 0 ]
  ! grep -q "login" "$NIX_CALLS"
  [[ "$output" == *"logged in"* ]]
}

@test "--claim reaches the login from the command line" {
  other_linux
  export GOTG_LIBRARY_DIR="$TMP/library"
  load_installer
  stub_steps
  install_gotg() { printf 'CLAIM=%s\n' "$CLAIM"; }
  run main --dry-run --claim https://gotg.example/claim/gotgi_y
  [ "$status" -eq 0 ]
  [[ "$output" == *"CLAIM=https://gotg.example/claim/gotgi_y"* ]]
}

@test "the library is locked by its path before anything builds from it, and update is told which it is" {
  # A Deck's first install: `nix run <dir>#update` on a library with no lock
  # evaluated a store copy of it, whose apps name that copy as the library;
  # update then tried to write a lock into the store and died.
  other_linux
  export GOTG_LIBRARY_DIR="$TMP/library"
  load_installer
  stub_nix
  stub_side_effects
  nix() {
    printf '%s GOTG_LIBRARY=%s\n' "$*" "${GOTG_LIBRARY:-}" >>"$NIX_CALLS"
    [[ "$1 $2" != "flake new" ]] || { mkdir -p "$3"; : >"$3/flake.nix"; }
    return 0
  }
  run install_gotg
  [ "$status" -eq 0 ]
  grep -qx "flake lock $TMP/library GOTG_LIBRARY=" "$NIX_CALLS"
  grep -qx "run $TMP/library#update GOTG_LIBRARY=$TMP/library" "$NIX_CALLS"
  [ "$(grep -n "flake lock\|#update" "$NIX_CALLS" | head -n1 | cut -d: -f2- | cut -d' ' -f1-2)" = "flake lock" ]
}

# --- staying awake -------------------------------------------------------------
#
# A Deck suspended 13 minutes into a build and froze it. The installer holds
# an idle/sleep inhibitor for as long as it runs; a stand-in records what it
# was asked and runs the holder, as systemd-inhibit does.

stub_inhibit() {
  INHIBIT_CALLS="$TMP/inhibit-calls"
  : >"$INHIBIT_CALLS"
  export GOTG_INHIBIT_BIN="$TMP/bin/systemd-inhibit"
  mkdir -p "$TMP/bin"
  cat >"$GOTG_INHIBIT_BIN" <<STUB
#!$(command -v bash)
printf '%s\n' "\$*" >>"$INHIBIT_CALLS"
while [[ "\$1" == --* ]]; do shift; done
exec "\$@"
STUB
  chmod +x "$GOTG_INHIBIT_BIN"
}

@test "the install holds idle and sleep off, and says to gotg update that it does" {
  stub_inhibit
  # In a shell of its own: the holder lives as long as the shell that took it.
  run bash -c "GOTG_INSTALL_LIB=1 . '$INSTALLER'; stay_awake; echo \"pid=\$\$ awake=\$GOTG_AWAKE\"; stay_awake; sleep 0.3" 3>&-
  [ "$status" -eq 0 ]
  pid="${output#pid=}"
  pid="${pid%% *}"
  [[ "$output" == *"awake=1"* ]]
  [ "$(wc -l <"$INHIBIT_CALLS")" -eq 1 ]
  [[ "$(cat "$INHIBIT_CALLS")" == "--what=idle:sleep "*"--mode=block tail --pid=$pid -f /dev/null" ]]
}

@test "the hold ends with the installer, however it ends" {
  stub_inhibit
  run bash -c "GOTG_INSTALL_LIB=1 . '$INSTALLER'; stay_awake; echo \$! >'$TMP/holder'; sleep 0.3; kill -9 \$\$" 3>&-
  holder="$(cat "$TMP/holder")"
  [ -n "$holder" ]
  # Gone, or a zombie nobody has reaped yet: either way it holds nothing.
  wait_for 5 bash -c "[[ ! -r /proc/$holder/stat || \$(awk '{print \$3}' /proc/$holder/stat) == Z ]]"
}

@test "a dry run, or a machine with no systemd-inhibit, holds nothing and still goes on" {
  load_installer
  stub_inhibit
  INHIBIT_BIN="$GOTG_INHIBIT_BIN"
  DRY_RUN=1 stay_awake
  [ -z "${GOTG_AWAKE:-}" ]
  INHIBIT_BIN="$TMP/nowhere"
  run stay_awake
  [ "$status" -eq 0 ]
  sleep 0.2 # lint: sleep-ok nothing may start; this is how long it is given
  [ ! -s "$INHIBIT_CALLS" ]
}

# --- /dev/uhid: a stream host's, never the install's to fail ---------------------
#
# The Deck's unattended run after #53: the build succeeded, then the uhid rule
# asked sudo for a password nobody could type, and the install stopped before
# the Steam shortcut.

sudo_refuses() {
  sudo() {
    printf 'sudo %s\n' "$*" >>"$SIDE"
    [[ "$1" != -n && "$1" != -v ]]
  }
}

the_deck() {
  steamos
  export GOTG_UINPUT="$TMP/uinput"
  : >"$GOTG_UINPUT"
  load_installer
  stub_side_effects
  sudo_refuses
  passwd() { echo "deck P 12/01/2026 0 99999 7 -1"; }
  steamos-readonly() { printf 'enabled\n'; }
  printf '%s\n' "$UDEV_RULE" >"$GOTG_UDEV_PATH"
}

@test "unattended on a set-up Deck: uinput is already done, uhid is one line, and the install goes on to Steam" {
  the_deck
  have_terminal() { return 1; }
  ensure_nix() { :; }
  ensure_flakes() { :; }
  install_gotg() { :; }
  add_to_steam() { echo "ADD_TO_STEAM"; }
  run main
  [ "$status" -eq 0 ]
  [[ "$output" == *"controllers can be published (already done)"* ]]
  [ "$(grep -c "DualSense emulation for a stream host needs /dev/uhid: run this installer from a terminal to allow it" <<<"$output")" -eq 1 ]
  [[ "$output" == *"ADD_TO_STEAM"* ]]
  [[ "$output" == *"Done."* ]]
  ! grep -q "sudo -v\|sudo tee\|steamos-readonly" "$SIDE"
}

@test "with a terminal, a refused password for uhid is the same one line, and nothing is unlocked" {
  the_deck
  have_terminal() { return 0; }
  run ensure_uhid
  [ "$status" -eq 0 ]
  grep -qx "sudo -v" "$SIDE"
  [[ "$output" == *"$UHID_WHY"* ]]
  ! grep -q "sudo tee\|steamos-readonly" "$SIDE"
}

@test "a uhid write that fails puts SteamOS back to read-only, warns, and does not end the install" {
  the_deck
  sudo() {
    printf 'sudo %s\n' "$*" >>"$SIDE"
    [[ "$1" != tee ]]
  }
  run bash -c "$(declare -f); $(declare -p | grep -E ' (GOTG_|UHID|UDEV|DRY_RUN|SIDE|C_|OS_RELEASE|OSTREE)' ); set -euo pipefail; ensure_uhid; echo AFTER"
  [ "$status" -eq 0 ]
  [[ "$output" == *"AFTER"* ]]
  [[ "$output" == *"$UHID_WHY"* ]]
  grep -qx "sudo steamos-readonly disable" "$SIDE"
  grep -qx "sudo steamos-readonly enable" "$SIDE"
}

@test "a dry run with nobody to ask says the uhid line; with a terminal it shows the rule it would write" {
  other_linux
  load_installer
  stub_side_effects
  sudo_refuses
  have_terminal() { return 1; }
  DRY_RUN=1 run ensure_uhid
  [ "$status" -eq 0 ]
  [[ "$output" == *"$UHID_WHY"* ]]
  [[ "$output" != *"would run"* ]]
  have_terminal() { return 0; }
  DRY_RUN=1 run ensure_uhid
  [ "$status" -eq 0 ]
  [[ "$output" == *"would run: write $UHID_RULE to $GOTG_UHID_UDEV_PATH"* ]]
  ! grep -q "sudo -v\|sudo tee" "$SIDE"
}

@test "the uhid line #53 put in the uinput rule's file counts as written: reboot, nothing asked" {
  other_linux
  load_installer
  stub_side_effects
  printf '%s\n%s\n' "$UDEV_RULE" "$UHID_RULE" >"$GOTG_UDEV_PATH"
  run ensure_uhid
  [ "$status" -eq 0 ]
  [[ "$output" == *"reboot"* ]]
  [ ! -s "$SIDE" ]
}

@test "a writable uhid is already done" {
  other_linux
  export GOTG_UHID="$TMP/uhid"
  : >"$GOTG_UHID"
  load_installer
  stub_side_effects
  run ensure_uhid
  [ "$status" -eq 0 ]
  [[ "$output" == *"already done"* ]]
  [ ! -s "$SIDE" ]
}

@test "an install that dies exits non-zero, inhibitor and all" {
  # A unit that ran it reported success after "error: sudo said no".
  stub_inhibit
  printf '#!%s\nexec bash -c '\''GOTG_INSTALL_LIB=1 . "$1"; ensure_nix() { :; }; ensure_flakes() { :; }; install_gotg() { die "sudo said no"; }; main'\'' _ %q\n' \
    "$(command -v bash)" "$INSTALLER" >"$TMP/run-installer"
  chmod +x "$TMP/run-installer"
  run "$TMP/run-installer" 3>&-
  [ "$status" -eq 1 ]
  [[ "$output" == *"error: sudo said no"* ]]
}

# --- every distro: ostree, the tools Nix's installer needs, Flatpak Steam -------

@test "Bazzite is an ostree system by its os-release, not SteamOS" {
  bazzite
  load_installer
  [ "$(machine_kind)" = ostree ]
  [ "$(machine_name)" = "Bazzite 43" ]
}

@test "a booted ostree is ostree whatever its os-release says" {
  fedora_workstation
  : >"$GOTG_OSTREE_BOOTED"
  load_installer
  [ "$(machine_kind)" = ostree ]
}

@test "Fedora Workstation, Debian and Arch are generic" {
  load_installer
  fedora_workstation
  [ "$(machine_kind)" = generic ]
  other_linux
  [ "$(machine_kind)" = generic ]
  printf 'ID=arch\nPRETTY_NAME="Arch Linux"\n' >"$GOTG_OS_RELEASE"
  [ "$(machine_kind)" = generic ]
}

@test "ostree gets Nix from the ostree planner, and --yes confirms it" {
  bazzite
  load_installer
  stub_side_effects
  sudo() { printf 'sudo %s\n' "$*" >>"$SIDE"; }
  nix_installer() { printf 'upstream %s\n' "$*" >>"$SIDE"; }
  nix_installer_ostree() { printf 'ostree %s\n' "$*" >>"$SIDE"; }
  run install_nix_ostree
  [ "$status" -eq 0 ]
  grep -qx "ostree install ostree" "$SIDE"
  YES=1 run install_nix_ostree
  grep -qx "ostree install ostree --no-confirm" "$SIDE"
  ! grep -q '^upstream' "$SIDE"
}

@test "on ostree the udev rule goes straight into /etc, with no steamos-readonly" {
  bazzite
  load_installer
  stub_side_effects
  steamos-readonly() { printf 'enabled\n'; }
  # Reads the rule, as tee does: a writer whose reader left early dies of SIGPIPE under load.
  sudo() {
    printf 'sudo %s\n' "$*" >>"$SIDE"
    [[ "$1" != tee ]] || cat >/dev/null
  }
  run write_udev_rule "$GOTG_UDEV_PATH" "$UDEV_RULE" uinput
  [ "$status" -eq 0 ]
  grep -qx "sudo tee $GOTG_UDEV_PATH" "$SIDE"
  ! grep -q steamos-readonly "$SIDE"
}

@test "a generic machine with systemd gets the daemon; without it, Nix for one user" {
  other_linux
  load_installer
  stub_side_effects
  ensure_tools() { :; }
  nix_installer() { printf 'upstream %s\n' "$*" >>"$SIDE"; }
  mkdir -p "$GOTG_SYSTEMD_DIR"
  YES=1 run install_nix_generic
  grep -qx "upstream --daemon --yes" "$SIDE"
  rmdir "$GOTG_SYSTEMD_DIR"
  run install_nix_generic
  [[ "$output" == *"no systemd here"* ]]
  grep -qx "upstream --no-daemon" "$SIDE"
}

@test "a missing xz is named by its Debian package and installed with --yes" {
  other_linux
  load_installer
  stub_side_effects
  command() {
    if [[ "$1" == -v && "$2" == xz ]]; then return 1; fi
    if [[ "$1" == -v && "$2" == apt-get ]]; then echo apt-get; return 0; fi
    builtin command "$@"
  }
  YES=1 run ensure_tools curl xz
  [ "$status" -eq 0 ]
  grep -q "apt-get install -y xz-utils" "$SIDE"
}

@test "a missing xz with nobody to ask stops, saying which package" {
  printf 'ID=arch\n' >"$GOTG_OS_RELEASE"
  load_installer
  stub_side_effects
  have_terminal() { return 1; }
  confirm() { return 1; }
  command() {
    if [[ "$1" == -v && ( "$2" == xz || "$2" == apt-get ) ]]; then return 1; fi
    if [[ "$1" == -v && "$2" == pacman ]]; then echo pacman; return 0; fi
    builtin command "$@"
  }
  run ensure_tools xz
  [ "$status" -ne 0 ]
  [[ "$output" == *"install xz and run this again"* ]]
  [ ! -s "$SIDE" ]
}

@test "a library made from another GOTG follows it, not the template's" {
  other_linux
  GOTG_FLAKE_REF="path:/src" load_installer
  LIBRARY_DIR="$TMP/lib"
  mkdir -p "$LIBRARY_DIR"
  printf '    gotg.url = "github:dscrawford/GamesOnTheGo";\n' >"$LIBRARY_DIR/flake.nix"
  set_library_gotg
  grep -qx '    gotg.url = "path:/src";' "$LIBRARY_DIR/flake.nix"
}

@test "a Flatpak Steam is let start GOTG on the host, and is closed and opened as a Flatpak" {
  other_linux
  load_installer
  stub_side_effects
  unset GOTG_STEAM_BIN
  FLATPAK_BIN="$TMP/bin/flatpak"
  mkdir -p "$TMP/bin"
  printf '#!%s\nprintf "flatpak %%s\\n" "$*" >>%q\n' "$(command -v bash)" "$SIDE" >"$FLATPAK_BIN"
  chmod +x "$FLATPAK_BIN"
  command() { if [[ "$1" == -v && "$2" == steam ]]; then return 1; fi; builtin command "$@"; }
  DRY_RUN=1
  have_terminal() { return 0; }
  pgrep() { return 0; }
  run add_to_steam
  [ "$status" -eq 0 ]
  [[ "$output" == *"would run: $FLATPAK_BIN override --user --talk-name=org.freedesktop.Flatpak --filesystem=$GOTG_STATE_DIR/launchers:ro com.valvesoftware.Steam"* ]]
  [[ "$output" == *"would run: $FLATPAK_BIN run com.valvesoftware.Steam -shutdown"* ]]
}

@test "a composefs root is set up for /nix and told to reboot, before any Nix" {
  bazzite
  export GOTG_NIX_DIR="$TMP/no-nix"
  load_installer
  stub_side_effects
  sudo() {
    printf 'sudo %s\n' "$*" >>"$SIDE"
    [[ "$1" != tee ]] || cat >>"$GOTG_PREPARE_ROOT"
  }
  findmnt() { echo "ro,relatime,seclabel"; }
  nix_installer_ostree() { printf 'ostree %s\n' "$*" >>"$SIDE"; }
  YES=1 run install_nix_ostree
  [ "$status" -eq 0 ]
  [[ "$output" == *"Reboot, then run this again"* ]]
  grep -qx 'transient = true' "$GOTG_PREPARE_ROOT"
  grep -qx "sudo rpm-ostree initramfs-etc --track=$GOTG_PREPARE_ROOT" "$SIDE"
  ! grep -q '^ostree' "$SIDE"

  # Run again before the reboot: nothing more is written.
  : >"$SIDE"
  YES=1 run install_nix_ostree
  [[ "$output" == *"Reboot, then run this again"* ]]
  [ "$(grep -c transient "$GOTG_PREPARE_ROOT")" -eq 1 ]
  ! grep -q 'rpm-ostree\|^ostree' "$SIDE"
}

@test "after the reboot / takes /nix, and the installer runs with chattr tolerated" {
  bazzite
  export GOTG_NIX_DIR="$TMP/no-nix"
  printf '[root]\ntransient = true\n' >"$GOTG_PREPARE_ROOT"
  load_installer
  stub_side_effects
  sudo() {
    printf 'sudo %s\n' "$*" >>"$SIDE"
    [[ "$1" != tee ]] || cat >/dev/null
  }
  findmnt() { echo "rw,relatime"; }
  nix_installer_ostree() { printf 'ostree %s\n' "$*" >>"$SIDE"; }
  YES=1 run install_nix_ostree
  [ "$status" -eq 0 ]
  grep -q 'sudo tee /etc/systemd/system/nix-directory.service.d/gotg-transient-root.conf' "$SIDE"
  grep -qx "ostree install ostree --no-confirm" "$SIDE"
}

@test "a prepare-root.conf with a [root] of its own is not edited behind the person's back" {
  bazzite
  export GOTG_NIX_DIR="$TMP/no-nix"
  printf '[root]\ntransient = false\n' >"$GOTG_PREPARE_ROOT"
  load_installer
  stub_side_effects
  findmnt() { echo "ro"; }
  YES=1 run install_nix_ostree
  [ "$status" -ne 0 ]
  [[ "$output" == *"add transient = true"* ]]
  [ ! -s "$SIDE" ]
}

@test "a machine with no rules.d yet gets one, then the rule" {
  other_linux
  export GOTG_UDEV_PATH="$TMP/etc/udev/rules.d/99-gotg-uinput.rules"
  load_installer
  stub_side_effects
  sudo() {
    printf 'sudo %s\n' "$*" >>"$SIDE"
    [[ "$1" != tee ]] || cat >/dev/null
  }
  run write_udev_rule "$GOTG_UDEV_PATH" "$UDEV_RULE" uinput
  [ "$status" -eq 0 ]
  [ "$(head -1 "$SIDE")" = "sudo mkdir -p $TMP/etc/udev/rules.d" ]
  grep -qx "sudo tee $GOTG_UDEV_PATH" "$SIDE"
}
