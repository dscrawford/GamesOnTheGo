#!/usr/bin/env bash
# After install.sh, on the machine it ran on: GOTG works, the rules are there,
# and a second run changes nothing.
#   install-verify.sh "<the install line, without --claim>"
set -euo pipefail
again="$1"
for profile in /nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh "$HOME/.nix-profile/etc/profile.d/nix.sh"; do
  # shellcheck disable=SC1090
  [[ -r "$profile" ]] && . "$profile"
done
export NIX_CONFIG="netrc-file = $HOME/.config/gotg/netrc"
gotg="$HOME/.local/state/gotg/app/bin/gotg"

nix --version
"$gotg" --version | grep -E '^gotg [0-9]'
nix registry list | grep -E '^user +flake:gotg '
nix run gotg#update -- --check
for rule in uinput uhid; do
  grep -q 'TAG+="uaccess"' "/etc/udev/rules.d/99-gotg-$rule.rules"
  # udevadm verify is systemd 254+; older ones only reload.
  if udevadm verify --help >/dev/null 2>&1; then udevadm verify "/etc/udev/rules.d/99-gotg-$rule.rules"; fi
done
if command -v getenforce >/dev/null 2>&1; then
  echo "SELinux: $(getenforce)"
  ls -Zd /nix/store
fi

out="$(bash -c "$again" 2>&1)" || { printf '%s\n' "$out"; exit 1; }
printf '%s\n' "$out"
grep -q 'Nix is here (already done)' <<<"$out"
grep -q 'logged in .*(already done)' <<<"$out"
grep -q 'a library in .*(already done)' <<<"$out"
if grep -q 'installing Nix' <<<"$out"; then exit 1; fi
echo "verified"
