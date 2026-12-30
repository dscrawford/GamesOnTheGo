#!/usr/bin/env bash
# The real installer, as `curl | bash`, in a distro's own systemd container.
#   install-distro.sh <image> <claim-url> <server-url>
set -euo pipefail
image="$1" claim="$2" server="$3"
src="$(cd "$(dirname "$0")/../.." && pwd)"
name="gotg-install-$(tr -c 'a-z0-9\n' - <<<"$image")"

# What a desktop of that distro has and its container image lacks. xz is taken
# off Debian and Ubuntu, so the installer's own preflight has to put it back.
case "$image" in
  debian* | ubuntu*)
    prep='apt-get update -q && DEBIAN_FRONTEND=noninteractive apt-get install -y -q systemd systemd-sysv dbus sudo curl ca-certificates procps udev passwd
          apt-get purge -y -q xz-utils || true
          useradd -m -s /bin/bash -G sudo gamer' ;;
  archlinux*)
    prep='pacman -Syu --noconfirm --needed sudo curl procps-ng systemd dbus
          useradd -m -s /bin/bash -G wheel gamer' ;;
  fedora*)
    prep='dnf install -y -q systemd dbus-broker sudo curl procps-ng shadow-utils systemd-udev tar xz
          useradd -m -s /bin/bash -G wheel gamer' ;;
  *) echo "no recipe for $image" >&2; exit 2 ;;
esac
# A person types a password here; CI has nobody to. The container's own resolver
# would take the host network's 127.0.0.53 and answer nothing (Fedora's did).
prep+=$'\nsystemctl mask systemd-resolved.service systemd-networkd.service 2>/dev/null || true'
prep+=$'\necho "gamer ALL=(ALL) NOPASSWD: ALL" >/etc/sudoers.d/gamer && chmod 440 /etc/sudoers.d/gamer'

docker rm -f "$name" >/dev/null 2>&1 || true
docker run --name "$name-prep" "$image" bash -euxc "$prep"
docker commit "$name-prep" "$name:ready" >/dev/null
docker rm "$name-prep" >/dev/null

docker run -d --name "$name" --privileged --cgroupns=host --network host \
  -v /sys/fs/cgroup:/sys/fs/cgroup:rw --tmpfs /run --tmpfs /run/lock \
  -v "$src:/src:ro" "$name:ready" /usr/lib/systemd/systemd >/dev/null
for _ in $(seq 60); do
  state="$(docker exec "$name" systemctl is-system-running 2>/dev/null || true)"
  [[ "$state" == running || "$state" == degraded ]] && break
  sleep 1
done
echo "systemd: $state"

as_gamer() { docker exec -u gamer -w /home/gamer -e USER=gamer -e HOME=/home/gamer "$name" bash -c "$1"; }
line="curl --proto '=file' -fsSL file:///src/install.sh | GOTG_FLAKE_REF=path:/src bash -s -- --yes --server $server"

echo "::group::install.sh"
as_gamer "$line --claim $claim"
echo "::endgroup::"
echo "::group::verify"
as_gamer "bash /src/.github/scripts/install-verify.sh \"$line\""
echo "::endgroup::"
