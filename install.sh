#!/usr/bin/env bash
# Put GOTG on a machine that has never heard of Nix.
#
#   curl --proto '=https' --tlsv1.2 -fsSL https://raw.githubusercontent.com/dscrawford/GamesOnTheGo/master/install.sh | bash
#
# Or, on a Steam Deck, download it and run it from Konsole in Desktop Mode.
#
# Not an AppImage and not a Flatpak, deliberately: what is being installed is
# *Nix*. A Flatpak is sandboxed and cannot create /nix, write a udev rule or
# reach Steam's shortcut file, and an AppImage bundles an application with its
# libraries -- this application's libraries are the Nix store. See docs/install.md.
#
# Idempotent: running it twice does nothing the second time. It needs a password
# for three things, each said before it asks -- /nix on SteamOS, Nix's own
# installer elsewhere, and making /dev/uinput openable so danstick can publish
# controllers.
set -euo pipefail

TEMPLATE_FLAKE="github:dscrawford/GamesOnTheGo"
FLAKE="${GOTG_FLAKE_REF:-$TEMPLATE_FLAKE}"
NIX_INSTALLER="${GOTG_NIX_INSTALLER:-https://nixos.org/nix/install}"
# The only installer with a planner for an ostree root (Bazzite, Silverblue):
# it bind-mounts /nix from /var and loads an SELinux policy for the store.
NIX_INSTALLER_OSTREE="${GOTG_NIX_INSTALLER_OSTREE:-https://install.determinate.systems/nix}"
# Overridable so the tests can put a SteamOS in front of it, and so a rule can
# be written somewhere harmless. Nothing else has a reason to set them.
OS_RELEASE="${GOTG_OS_RELEASE:-/etc/os-release}"
OSTREE_BOOTED="${GOTG_OSTREE_BOOTED:-/run/ostree-booted}"
SYSTEMD_DIR="${GOTG_SYSTEMD_DIR:-/run/systemd/system}"
PREPARE_ROOT="${GOTG_PREPARE_ROOT:-/etc/ostree/prepare-root.conf}"
NIX_DIR="${GOTG_NIX_DIR:-/nix}"
UDEV_PATH="${GOTG_UDEV_PATH:-/etc/udev/rules.d/99-gotg-uinput.rules}"
UINPUT="${GOTG_UINPUT:-/dev/uinput}"
UHID="${GOTG_UHID:-/dev/uhid}"
UHID_UDEV_PATH="${GOTG_UHID_UDEV_PATH:-/etc/udev/rules.d/99-gotg-uhid.rules}"
# Where GOTG keeps what it built, and where gotg's own config is: the same
# rule the client uses.
STATE_DIR="${GOTG_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/gotg}"
CONFIG_DIR="${GOTG_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/gotg}"
# Where a library is made when a machine has none (docs/nix-games.md), and
# the server it is a library of: the template names one, and a machine on
# another says so with --server or GOTG_SERVER.
LIBRARY_DIR="${GOTG_LIBRARY_DIR:-$CONFIG_DIR/library}"
SERVER="${GOTG_SERVER:-https://gotg.dcraw.net}"
TEMPLATE_SERVER="https://gotg.dcraw.net"
# An invite link, which is the whole of first contact when there is one.
CLAIM="${GOTG_CLAIM:-}"
MACHINE=""
# Unset in a container, a cron job, a systemd unit; sudo and chown need it.
USER="${USER:-$(id -un)}"
# --yes: nobody at the keyboard (CI, a kiosk). Every question takes its default.
YES="${GOTG_YES:-0}"

C_OK=$'\e[32m'; C_WARN=$'\e[33m'; C_ERR=$'\e[31m'; C_DIM=$'\e[2m'; C_OFF=$'\e[0m'
[[ -t 1 ]] || { C_OK=""; C_WARN=""; C_ERR=""; C_DIM=""; C_OFF=""; }

say() { printf '%s\n' "$*" >&2; }
step() { printf '%s==>%s %s\n' "$C_OK" "$C_OFF" "$*" >&2; }
skip() { printf '%s==>%s %s %s(already done)%s\n' "$C_DIM" "$C_OFF" "$*" "$C_DIM" "$C_OFF" >&2; }
warn() { printf '%s!!%s %s\n' "$C_WARN" "$C_OFF" "$*" >&2; }
die() { printf '%serror:%s %s\n' "$C_ERR" "$C_OFF" "$*" >&2; exit 1; }

# Every change goes through here, so --dry-run can show them instead.
# Namespaced: a DRY_RUN some other tool left exported must not quietly skip it.
DRY_RUN="${GOTG_DRY_RUN:-0}"
change() {
  if [[ "$DRY_RUN" == "1" ]]; then
    printf '%s   would run:%s %s\n' "$C_DIM" "$C_OFF" "$*" >&2
    return 0
  fi
  "$@"
}

# --- what machine is this ----------------------------------------------------

# SteamOS, by the file every SteamOS release has had. Not by hostname, and not
# by the presence of a `deck` user: somebody's desktop can have both.
is_steamos() {
  [[ -e "$OS_RELEASE" ]] || return 1
  grep -qiE '^(ID|ID_LIKE)=.*steamos' "$OS_RELEASE"
}

# Bazzite, Silverblue, Kinoite, Bluefin...: / is an ostree deployment, read-only
# (composefs), with /etc and /var writable. Booted is the proof; the variant is
# for an os-release read where nothing is booted (a container of the image).
is_ostree() {
  [[ -e "$OSTREE_BOOTED" ]] && return 0
  [[ -e "$OS_RELEASE" ]] || return 1
  grep -qiE '^VARIANT_ID="?(bazzite|silverblue|kinoite|sericea|onyx|cosmic-atomic|bluefin|aurora|coreos|iot)' "$OS_RELEASE"
}

machine_kind() {
  # ostree first: a Bazzite that ever names steamos in ID_LIKE must not have
  # /nix chowned on a root it cannot write.
  if is_ostree; then echo ostree; elif is_steamos; then echo steamos; else echo generic; fi
}

machine_name() {
  local name
  name="$(sed -nE 's/^PRETTY_NAME="?([^"]*)"?$/\1/p' "$OS_RELEASE" 2>/dev/null | head -n1)"
  printf '%s' "${name:-this machine}"
}

# The read-only root is SteamOS's, but the tool is what actually decides.
# Never on ostree, whose /etc takes the rule as it is, whatever shim it ships.
readonly_root() {
  ! is_ostree || return 1
  command -v steamos-readonly >/dev/null 2>&1 || return 1
  [[ "$(steamos-readonly status 2>/dev/null || echo enabled)" != "disabled" ]]
}

# --- sudo --------------------------------------------------------------------

# A Steam Deck ships with no password for `deck`, so sudo cannot ask for one
# and every prompt fails with a message about the terminal. Telling somebody
# that up front is the difference between a minute and an afternoon.
need_sudo() {
  if [[ "$DRY_RUN" == "1" ]]; then
    say "   would ask for your password"
    return 0
  fi
  command -v sudo >/dev/null 2>&1 || die "no sudo here, and this needs root for one or two steps"
  if sudo -n true 2>/dev/null; then
    return 0
  fi
  if is_steamos && ! passwd --status "$USER" 2>/dev/null | grep -qE ' (P|PS) '; then
    die "this account has no password, so sudo cannot ask for one.
     Set one first — run: passwd
     then run this again. (It is the Deck's own password, not your Steam one.)"
  fi
  say ""
  say "  The next step needs your password."
  say ""
  sudo -v || die "sudo said no"
}

# --- nix ---------------------------------------------------------------------

have_nix() { command -v nix >/dev/null 2>&1 || [[ -e /nix/var/nix/profiles/default/bin/nix ]]; }

# Put nix on PATH for the rest of this run. A fresh single-user install only
# reaches the shell that sources its profile, and this one did not.
use_nix() {
  local single="$HOME/.nix-profile/etc/profile.d/nix.sh"
  local daemon=/nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh
  # shellcheck disable=SC1090,SC1091 # written by the installer, not by us
  [[ -r "$single" ]] && . "$single"
  # shellcheck disable=SC1090,SC1091
  [[ -r "$daemon" ]] && . "$daemon"
  command -v nix >/dev/null 2>&1
}

# A pipe cannot go through `change`, so the download and the run are one command.
nix_installer() { curl --proto '=https' --tlsv1.2 -fsSL "$NIX_INSTALLER" | sh -s -- "$@"; }
nix_installer_ostree() { curl --proto '=https' --tlsv1.2 -fsSL "$NIX_INSTALLER_OSTREE" | sh -s -- "$@"; }

install_nix_steamos() {
  # SteamOS 3.5 and later ship /nix already, bind-mounted to the home
  # partition, and Valve keeps it across updates — which is the whole reason
  # this works at all. It belongs to root until somebody hands it over.
  if [[ ! -d /nix ]]; then
    die "no /nix on this SteamOS, so it is older than 3.5.
     Update SteamOS and run this again — before 3.5 the store had to be
     bind-mounted by hand, and that is not something to do behind your back."
  fi
  if [[ ! -w /nix ]]; then
    step "handing /nix to $USER"
    need_sudo
    change sudo chown "$USER" /nix
  fi
  step "installing Nix (single user — no daemon, nothing to keep running)"
  change nix_installer --no-daemon
}

# composefs (Fedora 42+, Bazzite) gives / no way to take a new directory, so
# the installer's `chattr -i /; mkdir /nix` fails. ostree's transient root lays a
# tmpfs over / at boot, where /nix can be made each boot; the store stays in /var.
root_takes_nix() {
  [[ -e "$NIX_DIR" ]] && return 0
  [[ "$(findmnt -no OPTIONS / 2>/dev/null)" == rw* ]]
}

transient_root_asked() { grep -qsE '^[[:space:]]*transient[[:space:]]*=[[:space:]]*(true|yes|1)' "$PREPARE_ROOT"; }

# 0: rebooting is what is left to do; the run stops there.
ask_transient_root() {
  if transient_root_asked; then
    say ""
    say "  / is set to take /nix from the next boot. Reboot, then run this again."
    return 0
  fi
  if [[ -e "$PREPARE_ROOT" ]] && grep -qsE '^\[root\]' "$PREPARE_ROOT"; then
    die "$PREPARE_ROOT already has a [root] section; add transient = true to it, run
     sudo rpm-ostree initramfs-etc --track=$PREPARE_ROOT, reboot, and run this again"
  fi
  say ""
  say "  This system's / cannot take a /nix directory (composefs). The fix is ostree's"
  say "  own transient root: / is rebuilt from the image each boot, and /nix with it."
  say "  It writes $PREPARE_ROOT and tracks it in the initramfs; then a reboot."
  confirm "   Set that up?" || [[ "$DRY_RUN" == "1" ]] ||
    die "without it Nix cannot go on this machine; see docs/install.md"
  step "letting / take /nix at boot (ostree root.transient)"
  need_sudo
  if [[ "$DRY_RUN" == "1" ]]; then
    change append "[composefs] enabled = yes, [root] transient = true" to "$PREPARE_ROOT"
  else
    printf '[composefs]\nenabled = yes\n[root]\ntransient = true\n' | sudo tee -a "$PREPARE_ROOT" >/dev/null ||
      die "could not write $PREPARE_ROOT"
  fi
  change sudo rpm-ostree initramfs-etc --track="$PREPARE_ROOT" || die "rpm-ostree could not track $PREPARE_ROOT"
  say ""
  say "  Reboot, then run this again: Nix goes on after the reboot."
}

# On a transient root `chattr -i /` has nothing to do and fails, which would
# fail the unit that makes /nix each boot; the mkdir is what matters.
tolerate_chattr() {
  local dropin=/etc/systemd/system/nix-directory.service.d/gotg-transient-root.conf
  [[ -e "$dropin" ]] && return 0
  if [[ "$DRY_RUN" == "1" ]]; then
    change write "ExecStartPre=-chattr -i /" to "$dropin"
    return 0
  fi
  sudo mkdir -p "$(dirname "$dropin")" || die "could not make $(dirname "$dropin")"
  printf '[Service]\nExecStartPre=\nExecStartPre=-chattr -i /\nExecStopPost=\nExecStopPost=-chattr +i /\n' |
    sudo tee "$dropin" >/dev/null || die "could not write $dropin"
}

install_nix_ostree() {
  if ! root_takes_nix; then
    ask_transient_root
    [[ "$DRY_RUN" == "1" ]] || exit 0
  fi
  step "installing Nix for an ostree system (Determinate's installer, /nix kept in /var)"
  need_sudo
  ! transient_root_asked || tolerate_chattr
  local args=(install ostree)
  [[ "$YES" != "1" ]] || args+=(--no-confirm)
  change nix_installer_ostree "${args[@]}"
}

# The daemon is what multi-user Nix is, and it is a systemd unit: a machine
# without systemd (a bare container) gets the single-user install instead.
install_nix_generic() {
  ensure_tools curl tar xz
  local args=(--daemon)
  [[ -d "$SYSTEMD_DIR" ]] || {
    warn "no systemd here, so Nix is installed for $USER alone, with no daemon"
    args=(--no-daemon)
  }
  [[ "$YES" != "1" ]] || args+=(--yes)
  step "installing Nix"
  need_sudo
  # --no-daemon wants /nix to exist and be ours.
  if [[ "${args[0]}" == --no-daemon && ! -w /nix ]]; then
    change sudo install -d -o "$USER" /nix
  fi
  change nix_installer "${args[@]}"
}

# The package each tool comes in, by package manager.
tool_package() {
  case "$1:$2" in
    apt-get:xz) echo xz-utils ;;
    *:*) echo "$2" ;;
  esac
}

package_manager() {
  local pm
  for pm in apt-get pacman dnf zypper; do
    command -v "$pm" >/dev/null 2>&1 && { echo "$pm"; return 0; }
  done
  return 1
}

# Nix's own installer is a tarball: xz to unpack it, tar to read it, curl to
# fetch it. A minimal Debian or a container has none of xz, and Nix's error
# for that is a page of shell. Missing ones are named and, if allowed, installed.
ensure_tools() {
  local tool missing=() pm pkgs=()
  for tool in "$@"; do
    command -v "$tool" >/dev/null 2>&1 || missing+=("$tool")
  done
  ((${#missing[@]})) || return 0
  pm="$(package_manager)" || die "this needs ${missing[*]}, and there is no package manager here I know to install them with"
  for tool in "${missing[@]}"; do pkgs+=("$(tool_package "$pm" "$tool")"); done
  if [[ "$YES" != "1" && "$DRY_RUN" != "1" ]] &&
    ! confirm "   Nix's installer needs ${missing[*]}. Install ${pkgs[*]} with $pm?"; then
    die "install ${pkgs[*]} and run this again"
  fi
  step "installing ${pkgs[*]} (for Nix's installer)"
  need_sudo
  case "$pm" in
    apt-get) change sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y "${pkgs[@]}" ||
      { change sudo apt-get update -q && change sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y "${pkgs[@]}"; } ;;
    pacman) change sudo pacman -S --needed --noconfirm "${pkgs[@]}" ;;
    dnf) change sudo dnf install -y "${pkgs[@]}" ;;
    zypper) change sudo zypper --non-interactive install "${pkgs[@]}" ;;
  esac || die "could not install ${pkgs[*]}"
}

# `nix profile add`, and upgrading a profile entry by name, both arrived in
# 2.30. An older Nix would be handed commands it does not know.
NIX_MIN="2.30"
check_nix_version() {
  local found major minor
  found="$(nix --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+(\.[0-9]+)?' | head -1)"
  if [[ -z "$found" ]]; then
    warn "could not read this Nix's version; continuing as if it were new enough"
    return 0
  fi
  IFS=. read -r major minor _ <<<"$found"
  if ((major < ${NIX_MIN%.*} || (major == ${NIX_MIN%.*} && minor < ${NIX_MIN#*.}))); then
    die "Nix $found is older than $NIX_MIN, which this needs.
     Upgrade it and run this again: nix upgrade-nix
     (with sudo on a machine that runs the Nix daemon)"
  fi
}

ensure_nix() {
  if have_nix && use_nix; then
    skip "Nix is here"
    check_nix_version
    return 0
  fi
  case "$(machine_kind)" in
    ostree) install_nix_ostree ;;
    steamos) install_nix_steamos ;;
    *) install_nix_generic ;;
  esac
  # A dry run installed nothing, so there is no Nix to find.
  [[ "$DRY_RUN" != "1" ]] || return 0
  use_nix || die "Nix installed but is not on PATH. Open a new terminal and run this again."
}

# Flakes are still behind a flag, and GOTG is a flake.
ensure_flakes() {
  local conf="${XDG_CONFIG_HOME:-$HOME/.config}/nix/nix.conf"
  # Asked of nix, not read from one file: a daemon install (the Determinate
  # installer's, for one) turns flakes on in /etc/nix/nix.conf.
  if nix config show experimental-features 2>/dev/null | grep -qw flakes ||
    { [[ -f "$conf" ]] && grep -qE '^[^#]*experimental-features.*flakes' "$conf"; }; then
    skip "flakes are on"
    return 0
  fi
  step "turning on flakes"
  change mkdir -p "$(dirname "$conf")"
  if [[ "$DRY_RUN" == "1" ]]; then
    change append "experimental-features = nix-command flakes" to "$conf"
  else
    printf 'experimental-features = nix-command flakes\n' >>"$conf"
  fi
}

# --- controllers -------------------------------------------------------------

# danstick publishes each controller as a new device through /dev/uinput, and
# cannot open it without permission. `uaccess` gives it to whoever is logged in
# at the seat, which is the right answer on a handheld.
UDEV_RULE='KERNEL=="uinput", SUBSYSTEM=="misc", TAG+="uaccess", OPTIONS+="static_node=uinput"'
# Sunshine makes a streamed DualSense through uhid; without it, it logged
# "failed to open /dev/uhid: Permission denied" and streamed an Xbox pad.
UHID_RULE='KERNEL=="uhid", SUBSYSTEM=="misc", TAG+="uaccess", OPTIONS+="static_node=uhid"'
UHID_WHY="DualSense emulation for a stream host needs /dev/uhid: run this installer from a terminal to allow it"

ensure_uinput() {
  if [[ -w "$UINPUT" ]]; then
    skip "controllers can be published"
    return 0
  fi
  if [[ -f "$UDEV_PATH" ]] && grep -qF 'uinput' "$UDEV_PATH"; then
    warn "the rule is written but /dev/uinput is still not writable — a reboot applies it"
    return 0
  fi

  step "letting GOTG publish controllers (/dev/uinput)"
  need_sudo
  write_udev_rule "$UDEV_PATH" "$UDEV_RULE" uinput
}

# Only a stream host needs it, so it never fails the install: with nobody to
# ask, or a password refused, it says so and the install goes on. A Deck whose
# unattended update died here after its build had succeeded is why.
ensure_uhid() {
  if [[ -w "$UHID" ]]; then
    skip "a stream host can make a DualSense (/dev/uhid)"
    return 0
  fi
  # #53 wrote it into the uinput rule's file.
  if grep -qsF '"uhid"' "$UHID_UDEV_PATH" "$UDEV_PATH"; then
    warn "the uhid rule is written but /dev/uhid is still not writable — a reboot applies it"
    return 0
  fi
  if ! sudo -n true 2>/dev/null && ! have_terminal; then
    warn "$UHID_WHY"
    return 0
  fi

  step "letting a stream host make a DualSense (/dev/uhid)"
  if [[ "$DRY_RUN" == "1" ]]; then
    say "   would ask for your password"
  elif ! sudo -n true 2>/dev/null; then
    say "   The next step needs your password."
    sudo -v || {
      warn "$UHID_WHY"
      return 0
    }
  fi
  # A subshell, so a die in the write ends only this step.
  (write_udev_rule "$UHID_UDEV_PATH" "$UHID_RULE" uhid) || warn "$UHID_WHY"
}

# One rule, written and applied, with sudo already granted.
write_udev_rule() {
  local path="$1" rule="$2" name="$3" relock=0
  if readonly_root; then
    # SteamOS keeps / read-only and puts it back on every update, so this rule
    # is not permanent. Said out loud at the end rather than discovered later.
    change sudo steamos-readonly disable || die "could not unlock the system partition"
    relock=1
    if [[ "$DRY_RUN" != "1" ]]; then
      # A failure or Ctrl-C from here on must not leave / writable.
      trap 'sudo steamos-readonly enable || warn "the system partition is still writable; run: sudo steamos-readonly enable"' EXIT
      trap 'exit 130' INT TERM
    fi
  fi
  if [[ "$DRY_RUN" == "1" ]]; then
    change write "$rule" to "$path"
  else
    # A minimal install (a container, a fresh Arch) may have no rules.d yet.
    sudo mkdir -p "$(dirname "$path")" || die "could not make $(dirname "$path")"
    printf '%s\n' "$rule" | sudo tee "$path" >/dev/null || die "could not write $path"
  fi
  change sudo udevadm control --reload-rules || true
  change sudo udevadm trigger --subsystem-match=misc --sysname-match="$name" || true
  change sudo modprobe -q "$name" || true
  if ((relock)); then
    trap - EXIT INT TERM
    change sudo steamos-readonly enable || warn "could not put the system partition back to read-only"
  fi
}

# --- gotg --------------------------------------------------------------------
#
# Nothing of GOTG goes in a profile. Games are played from a library
# (docs/nix-games.md): a flake made from this repository's template, naming
# the server and pinning its catalog, each game an output of it; the picker,
# the Steam entries and the rebuild after an upgrade are its apps. What Steam
# starts is the copy `#update` keeps under ~/.local/state/gotg, so a launch
# never evaluates a flake.

# The library a machine already uses, if gotg has been told of one: the
# `library` key of its config, read without jq, which a Deck has only once
# Nix is here.
configured_library() {
  [[ -f "$CONFIG_DIR/config.json" ]] || return 1
  local lib
  lib="$(grep -oE '"library"[[:space:]]*:[[:space:]]*"[^"]*"' "$CONFIG_DIR/config.json" | head -n1 | sed -E 's/.*:[[:space:]]*"([^"]*)"/\1/')"
  [[ -n "$lib" && -f "$lib/flake.nix" ]] || return 1
  printf '%s' "$lib"
}

# A library: the one configured, the one in the usual place, or a new one
# from the template. One already here follows this repository to the newest
# -- that is what an upgrade is now.
ensure_library() {
  local known
  if known="$(configured_library)"; then
    LIBRARY_DIR="$known"
  fi
  if [[ -f "$LIBRARY_DIR/flake.nix" ]]; then
    skip "a library in $LIBRARY_DIR"
    step "moving its gotg to the newest"
    change nix flake update gotg --flake "$LIBRARY_DIR" ||
      warn "could not update the library's gotg; what it has is what builds"
  else
    step "making a library in $LIBRARY_DIR, of $SERVER"
    change nix flake new "$LIBRARY_DIR" -t "$FLAKE#library" ||
      die "could not make a library from $FLAKE#library"
    set_library_server
    set_library_gotg
  fi
}

# The template is a library of one server; this machine's may be another.
# Both places the template names it -- the server, and the catalog's url --
# so a library and the netrc its login writes agree on the host.
set_library_server() {
  [[ "$SERVER" != "$TEMPLATE_SERVER" ]] || return 0
  [[ "$SERVER" == http://* || "$SERVER" == https://* ]] || die "--server wants an http(s) url: $SERVER"
  local flake="$LIBRARY_DIR/flake.nix"
  if [[ "$DRY_RUN" == "1" ]]; then
    change replace "$TEMPLATE_SERVER" with "${SERVER%/}" in "$flake"
    return 0
  fi
  sed -i "s|$TEMPLATE_SERVER|${SERVER%/}|g" "$flake" || die "could not write $SERVER into $flake"
}

# A library made from another GOTG (a fork, a checkout in CI) follows that one,
# not the template's: otherwise the installer tested is not the GOTG installed.
set_library_gotg() {
  [[ "$FLAKE" != "$TEMPLATE_FLAKE" ]] || return 0
  local flake="$LIBRARY_DIR/flake.nix"
  if [[ "$DRY_RUN" == "1" ]]; then
    change replace "$TEMPLATE_FLAKE" with "$FLAKE" in "$flake"
    return 0
  fi
  sed -i "s|gotg.url = \"$TEMPLATE_FLAKE\"|gotg.url = \"$FLAKE\"|" "$flake" || die "could not write $FLAKE into $flake"
}

# The token, before anything reads the library: its catalog is a flake input
# Nix fetches with the token as a netrc password, so a library built before
# a login is a 401 in nix's own words. The login app of this repository, not
# the library's -- that one is itself behind the catalog.
ensure_login() {
  if [[ -s "$CONFIG_DIR/netrc" ]]; then
    skip "logged in ($CONFIG_DIR/netrc)"
    return 0
  fi
  if [[ -n "$CLAIM" ]]; then
    step "signing in with the invite link"
    change nix run "$FLAKE#login" -- --claim "$CLAIM" ${MACHINE:+--machine "$MACHINE"} ||
      die "the invite link did not sign in"
  else
    step "signing in to $SERVER (the token, from whoever runs it)"
    change nix run "$FLAKE#login" -- --server "$SERVER" || die "could not sign in to $SERVER"
  fi
}

# The picker, the launcher and every game already here, built from the
# library into the roots Steam starts; then gotg is told where the writable
# copy of the library is, so the picker can move its catalog pin. The netrc
# is named outright: `gotg login` could only ask Nix to read it where the
# user's nix.conf is its own to write.
build_library() {
  step "building the picker, and any game already here, from $LIBRARY_DIR"
  export NIX_CONFIG="netrc-file = $CONFIG_DIR/netrc${NIX_CONFIG:+
$NIX_CONFIG}"
  # Locked by its path first: Nix writes no lock through a store copy, and
  # `nix run <dir>#update` on an unlocked library evaluated one -- whose apps
  # then named that copy as the library, and update tried to lock it there.
  # GOTG_LIBRARY for the same reason: gotg is not told of the library until
  # after this, and the copy is not where a pin can be moved.
  change nix flake lock "$LIBRARY_DIR" || die "could not lock $LIBRARY_DIR (is the token right?)"
  GOTG_LIBRARY="$LIBRARY_DIR" change nix run "$LIBRARY_DIR#update" || die "could not build GOTG from $LIBRARY_DIR"
  change "$STATE_DIR/app/bin/gotg" library "$LIBRARY_DIR" ||
    warn "could not point gotg at $LIBRARY_DIR; run: $STATE_DIR/app/bin/gotg library $LIBRARY_DIR"
}

# From before libraries: gotg and gotg-ui in the Nix profile. Left there they
# sit on PATH ahead of what the library builds, a day older every day.
leave_profile() {
  local have=()
  mapfile -t have < <(nix profile list --json 2>/dev/null |
    grep -oE '"(gotg|gotg-ui)":' | tr -d '":' | sort -u || true)
  ((${#have[@]})) || return 0
  step "taking ${have[*]} out of the Nix profile: the library has them now"
  change nix profile remove "${have[@]}" ||
    warn "could not remove ${have[*]} from the profile; run: nix profile remove ${have[*]}"
}

install_gotg() {
  ensure_library
  ensure_login
  build_library
  leave_profile
}

# A yes-or-no put to the person, on the terminal if there is one. Through a
# pipe (curl | bash) stdin is the script itself, so the question goes to
# /dev/tty; with no terminal at all the answer is no.
#
# The prompt is written to /dev/tty rather than passed to `read -p`, which
# looks like the same thing and is not: read writes its prompt to stderr, and
# the redirection that hides "no such device" on a machine without a
# controlling terminal hid the question too. What that looked like was a
# hang -- the installer stopped at "putting GOTG in your Steam library" with
# nothing on screen, waiting for an answer to a question it had never asked.
confirm() {
  local answer
  [[ "$DRY_RUN" != "1" ]] || return 1
  [[ "$YES" != "1" ]] || return 0
  # stderr is silenced before /dev/tty is opened, not after: a machine with no
  # controlling terminal fails the redirection itself, and that complaint is
  # the shell's, printed before any redirection on the same line has taken
  # effect. The other order answers no and says "No such device" while doing it.
  printf '%s [Y/n] ' "$1" 2>/dev/null >/dev/tty || return 1
  read -r answer 2>/dev/null </dev/tty || return 1
  [[ -z "$answer" || "$answer" =~ ^[Yy] ]]
}

# Whether confirm has anybody to ask; a dry run without one would otherwise
# promise a Steam restart the real run never does.
have_terminal() { { : </dev/tty; } 2>/dev/null; }

# How long to give Steam to shut down before giving up on it, and which
# program Steam is -- named so a test can stand one in.
STEAM_WAIT="${STEAM_WAIT:-30}"
STEAM_BIN="${GOTG_STEAM_BIN:-steam}"
FLATPAK_STEAM="com.valvesoftware.Steam"
FLATPAK_BIN="${GOTG_FLATPAK_BIN:-flatpak}"

# Steam from Flathub (Silverblue, Kinoite; Bazzite's own is native), and only
# where no native one is: the client looks in the native library first too.
flatpak_steam() {
  [[ -z "${GOTG_STEAM_BIN:-}" ]] || return 1
  ! command -v steam >/dev/null 2>&1 || return 1
  command -v "$FLATPAK_BIN" >/dev/null 2>&1 || return 1
  "$FLATPAK_BIN" info "$FLATPAK_STEAM" >/dev/null 2>&1
}

# A Flatpak Steam sees neither /nix nor ~/.local/state, so its entry could not
# even read the launcher. It is let read GOTG's launchers, and talk to the
# host's flatpak-spawn, which the launcher uses to start the picker out here.
allow_flatpak_steam() {
  step "letting the Flatpak Steam start GOTG on the host"
  change "$FLATPAK_BIN" override --user --talk-name=org.freedesktop.Flatpak \
    --filesystem="$STATE_DIR/launchers:ro" "$FLATPAK_STEAM" ||
    warn "could not change the Flatpak Steam's permissions; its GOTG entry will not start"
}

# The picker, in Steam's library. Steam rewrites its shortcut file when it
# exits and reads it once at start, so this only lands while Steam is closed
# -- and on a Deck in Desktop Mode it is open. Asked, then: closed, added,
# started again. Declined, or with nobody to ask: gotg queues the shortcut
# itself, and the next `gotg steam` command run with Steam closed applies it.
add_to_steam() {
  # The launcher the library built: in a dry run it may not be there yet.
  local gotg="$STATE_DIR/app/bin/gotg"
  [[ "$DRY_RUN" == "1" || -x "$gotg" ]] || return 0
  step "putting GOTG in your Steam library"
  local steam=("$STEAM_BIN")
  if flatpak_steam; then
    steam=("$FLATPAK_BIN" run "$FLATPAK_STEAM")
    allow_flatpak_steam
  fi
  if ! pgrep -x steam >/dev/null 2>&1; then
    change "$gotg" steam picker || warn "could not add the Steam shortcut; run '$gotg steam picker' yourself"
    return 0
  fi

  if [[ "$DRY_RUN" == "1" ]] && ! have_terminal; then
    say "   Steam is open and there is no terminal to ask; the shortcut would be queued"
    change "$gotg" steam picker
    return 0
  fi
  if [[ "$DRY_RUN" == "1" ]]; then
    say "   Steam is open; you would be asked to close it, then GOTG added and Steam started again"
    change "${steam[@]}" -shutdown
    change "$gotg" steam picker
    change "${steam[@]}"
    return 0
  fi
  if ! confirm "   Steam is open, and can only take a new entry while closed. Close it now?"; then
    "$gotg" steam picker >/dev/null 2>&1 || true
    warn "the shortcut is queued. Close Steam, run: $gotg steam picker
     and start Steam again -- it reads its library once, at startup."
    return 0
  fi

  say "   closing Steam"
  "${steam[@]}" -shutdown >/dev/null 2>&1 || true
  local waited=0
  while pgrep -x steam >/dev/null 2>&1 && ((waited < STEAM_WAIT)); do
    sleep 1
    waited=$((waited + 1))
  done
  if pgrep -x steam >/dev/null 2>&1; then
    "$gotg" steam picker >/dev/null 2>&1 || true
    warn "Steam did not close in ${STEAM_WAIT}s; the shortcut is queued. Close Steam, run:
     $gotg steam picker, and start Steam again."
    return 0
  fi
  "$gotg" steam picker || warn "could not add the Steam shortcut; run '$gotg steam picker' yourself"
  say "   starting Steam again"
  # Detached: Steam must outlive this script, and its output is its own.
  (setsid "${steam[@]}" >/dev/null 2>&1 &)
}

# A Deck slept mid-build on its idle timer. Held until this shell ends, however
# it ends; GOTG_AWAKE tells the `gotg update` it runs that it is held already.
INHIBIT_BIN="${GOTG_INHIBIT_BIN:-systemd-inhibit}"
stay_awake() {
  [[ "$DRY_RUN" != "1" && -z "${GOTG_AWAKE:-}" ]] || return 0
  command -v "$INHIBIT_BIN" >/dev/null 2>&1 || return 0
  "$INHIBIT_BIN" --what=idle:sleep --who=GOTG --why="installing GOTG" --mode=block \
    tail --pid=$$ -f /dev/null </dev/null >/dev/null 2>&1 &
  export GOTG_AWAKE=1
}

# --- the run -----------------------------------------------------------------

main() {
  local arg
  while (($#)); do
    arg="$1"
    shift
    case "$arg" in
      --dry-run | -n) DRY_RUN=1 ;;
      --yes | -y) YES=1 ;;
      --server)
        [[ $# -gt 0 ]] || die "--server wants a url"
        SERVER="$1"
        shift
        ;;
      --server=*) SERVER="${arg#--server=}" ;;
      --claim)
        [[ $# -gt 0 ]] || die "--claim wants an invite url"
        CLAIM="$1"
        shift
        ;;
      --claim=*) CLAIM="${arg#--claim=}" ;;
      --machine)
        [[ $# -gt 0 ]] || die "--machine wants a name"
        MACHINE="$1"
        shift
        ;;
      --machine=*) MACHINE="${arg#--machine=}" ;;
      -h | --help)
        say "usage: install.sh [--dry-run] [--yes] [--server <url>] [--claim <url> [--machine <name>]]"
        say "  --dry-run       print what would change, change nothing"
        say "  --yes           nobody to ask: every question takes its default (also GOTG_YES=1)"
        say "  --server <url>  the GOTG server the library is of (default $TEMPLATE_SERVER; also GOTG_SERVER)"
        say "  --claim <url>   sign in with an invite link (also GOTG_CLAIM); else the token is asked for"
        say "  --machine <name> this machine's name, for an invite that leaves it to you (e.g. deck)"
        exit 0
        ;;
      *) die "unknown option: $arg (try --help)" ;;
    esac
  done
  [[ "$DRY_RUN" == "1" ]] && say "  (dry run: nothing will be changed)"
  say ""
  say "  GOTG — installing onto $(machine_name) ($(machine_kind))"
  say ""

  ensure_tools curl

  stay_awake
  ensure_nix
  ensure_flakes
  install_gotg
  ensure_uinput
  ensure_uhid
  add_to_steam

  say ""
  if [[ "$DRY_RUN" == "1" ]]; then
    say "${C_OK}Dry run done. Nothing was changed.${C_OFF}"
    return 0
  fi
  say "${C_OK}Done.${C_OFF}"
  say ""
  say "  nix run gotg#login        sign in: the token for your server"
  say "  nix run gotg#ui           the picker, for a controller and a sofa"
  say "  nix search gotg zelda     what there is; nix run gotg#n64.usa.<id> plays one"
  say "  (gotg names $LIBRARY_DIR in your flake registry)"
  say ""
  if [[ "$(machine_kind)" == steamos ]]; then
    say "  Restart Steam to see GOTG in your library. It reads its shortcut file"
    say "  once, at startup."
    say ""
    say "${C_WARN}  A SteamOS update wipes the system partition, which takes the"
    say "  controller permission with it. Your games and Nix survive — they are on"
    say "  the home partition. Run this installer again after an update to put it"
    say "  back.${C_OFF}"
    say ""
  fi
}

# Sourced rather than run when the tests want the decisions without the
# installing: every step above is a function, and this is the only line that
# does anything.
[[ "${GOTG_INSTALL_LIB:-0}" == "1" ]] && return 0

main "$@"
