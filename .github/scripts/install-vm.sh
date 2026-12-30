#!/usr/bin/env bash
# The real installer on Fedora CoreOS under KVM: rpm-ostree, a composefs
# read-only /, SELinux enforcing. What Bazzite and Silverblue are built on.
#   install-vm.sh <work-dir> <claim-url> <server-url>
set -euo pipefail
work="$1" claim="$2" server="$3"
src="$(cd "$(dirname "$0")/../.." && pwd)"
mkdir -p "$work"
cd "$work"

url="$(curl -fsSL https://builds.coreos.fedoraproject.org/streams/stable.json |
  jq -r '.architectures.x86_64.artifacts.qemu.formats."qcow2.xz".disk.location')"
echo "image: $url"
[[ -f fcos.qcow2 ]] || { curl -fsSL "$url" | xz -d >fcos.qcow2; }
qemu-img create -q -f qcow2 -F qcow2 -b fcos.qcow2 disk.qcow2 40G

ssh-keygen -q -t ed25519 -N "" -f key <<<y >/dev/null
jq -n --arg key "$(cat key.pub)" \
  '{ignition: {version: "3.4.0"}, passwd: {users: [{name: "core", sshAuthorizedKeys: [$key]}]}}' >config.ign

boot() {
  qemu-system-x86_64 -enable-kvm -cpu host -smp 4 -m 10240 -display none -daemonize -pidfile qemu.pid \
    -drive if=virtio,file=disk.qcow2 -fw_cfg name=opt/com.coreos/config,file=config.ign \
    -nic user,model=virtio,hostfwd=tcp:127.0.0.1:2222-:22 -serial file:serial.log
  for _ in $(seq 120); do
    vm true 2>/dev/null && return 0
    sleep 5
  done
  tail -50 serial.log >&2
  return 1
}
vm() {
  ssh -q -i key -p 2222 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
    -o ConnectTimeout=5 -o ServerAliveInterval=30 core@127.0.0.1 "$@"
}

# The server as the VM's own 127.0.0.1: the client takes an http claim only from loopback.
tunnel() {
  ssh -q -f -N -i key -p 2222 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
    -o ExitOnForwardFailure=yes -o ServerAliveInterval=30 -R 8787:127.0.0.1:8787 core@127.0.0.1
}

boot
tunnel
vm 'cat /etc/os-release; getenforce; findmnt -no FSTYPE,OPTIONS /; ls -l /run/ostree-booted'
tar -C "$src" --exclude=.git --exclude='./result*' -czf - . | vm 'mkdir -p src && tar -C src -xzf -'

reboot_vm() {
  vm 'sudo systemctl reboot' || true
  sleep 30
  for _ in $(seq 60); do vm true 2>/dev/null && { tunnel; return 0; }; sleep 5; done
  tail -50 serial.log >&2
  return 1
}

line="curl --proto '=file' -fsSL file://\$HOME/src/install.sh | GOTG_FLAKE_REF=path:\$HOME/src bash -s -- --yes --server $server"
echo "::group::install.sh"
vm "$line --claim $claim" 2>&1 | tee install.log
echo "::endgroup::"
# composefs: the first run sets up a transient root and asks for a reboot.
if grep -q 'Reboot, then run this again' install.log; then
  echo "::group::install.sh, after the reboot it asked for"
  reboot_vm
  vm 'findmnt -no OPTIONS /; cat /etc/ostree/prepare-root.conf'
  vm "$line --claim $claim"
  echo "::endgroup::"
fi
echo "::group::verify"
vm "bash src/.github/scripts/install-verify.sh \"$line\""
echo "::endgroup::"

# /nix on ostree is a bind mount from /var that a unit brings up at boot.
echo "::group::verify, after a reboot"
reboot_vm
vm 'findmnt /nix'
vm "bash src/.github/scripts/install-verify.sh \"$line\""
echo "::endgroup::"
