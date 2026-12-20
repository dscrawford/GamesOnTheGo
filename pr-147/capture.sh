#!/usr/bin/env bash
# Real CLI runs against a real local GOTG service; one isolated HOME per device.
# Desktop-only tools (nix build, systemctl, Sunshine) are the bats suite's recorders (demo/stubs.sh).
set -u
D=/workspace/demo; OUT=/workspace/viz/out; mkdir -p $OUT; rm -f $OUT/*.txt $OUT/.raw*
[ -f $D/svc.pid ] && kill $(cat $D/svc.pid) 2>/dev/null; sleep 1
rm -rf $D/state $D/devices; mkdir -p $D/state/{saves,files,lib,art,logs,ports}
(setsid $D/svc.sh > $D/svc.log 2>&1 & echo $! > $D/svc.pid); sleep 2
redact() { sed -E -e "s#$D/devices/[a-z0-9]+#~#g" -e 's#http://127.0.0.1:8765#https://gotg.example#g' \
  -e "s#/workspace/demo/stubs/lib#~/.config/gotg/library#g" -e 's#gotgi_[A-Za-z0-9_-]+#gotgi_<redacted>#g' -e 's#gotg_…[A-Za-z0-9_-]{4}#gotg_…<redacted>#g'; }
# step <file> <device> <shown command> [real command]
step() {
  local f=$1 dev=$2 shown=$3 real=${4:-$3}
  echo "\$ $shown" >> $OUT/$f.txt
  ( . $D/dev.sh $dev; [ $dev = admin ] && export GOTG_ADMIN_TOKEN=admin-token GOTG_SERVICE_URL=http://127.0.0.1:8765
    [ $dev = desktop ] && . $D/stubs.sh; cd ~; eval "$real" 2>&1 </dev/null ) > $OUT/.raw
  cat $OUT/.raw >> $OUT/.rawall; redact < $OUT/.raw >> $OUT/$f.txt
}
claim() { grep -o "http://[^ ]*claim/gotgi_[A-Za-z0-9_-]*" $OUT/.raw | head -1; }
step help admin "gotg stream help"
step admin-help admin "gotg admin help"
step login-help admin "gotg login --help"

# 1. Accounts: the Deck as daniel (the mistake), the desktop and a second Deck as dscrawford.
step wrong-invite admin "gotg admin invite daniel-deck"; C=$(claim)
step wrong-login deck "gotg login --claim <claim url>" "gotg login --claim $C"
step invite admin "gotg admin invite dscrawford-desktop --user dscrawford"; C=$(claim)
step login-desktop desktop "GOTG_API_FILE=~/.config/gotg/stream-api.json gotg login --claim <claim url>" "GOTG_API_FILE=~/.config/gotg/stream-api.json gotg login --claim $C"
step invite-deck admin "gotg admin invite dscrawford-deck --user dscrawford"; C=$(claim)
step login-deck deck2 "gotg login --claim <claim url>" "gotg login --claim $C"
step tokens admin "gotg admin tokens"

# 2./3. Host before the grant, the grant, the host.
HOST="gotg stream host --as ~/.config/gotg/stream-api.json --name desktop --address 100.122.87.62,192.168.0.59"
step host-refused desktop "$HOST"
step grant admin "gotg admin stream grant dscrawford"
step grant admin "gotg admin stream list"
step host desktop "$HOST"
step status desktop "gotg stream status"

# Who sees it.
step hosts-deck2 deck2 "gotg stream hosts"
step hosts-daniel deck "gotg stream hosts"
step grant-daniel admin "gotg admin stream grant daniel"
step hosts-daniel2 deck "gotg stream hosts"

# Address order: LAN first is what Moonlight gets.
step lan-first desktop "gotg stream host --address 192.168.0.59,100.122.87.62"
step lan-first deck2 "gotg stream hosts"
step tailnet-first desktop "gotg stream host --address 100.122.87.62,192.168.0.59"
step tailnet-first deck2 "gotg stream hosts"

# The rows to read in status, on their own.
step status-rows desktop "gotg stream status | grep -E '^(owner|offers|registry)'"
# Heartbeat stopped: nothing posts for longer than the registry keeps a host.
sleep ${STALE_WAIT:-190}
step stale desktop "gotg stream status | grep -E '^registry'"
step stale deck2 "gotg stream hosts"
# Grant taken back: the next beat is refused, and status says why.
step revoked admin "gotg admin stream revoke dscrawford"
step revoked desktop "gotg stream beat"
step revoked desktop "gotg stream status | grep -E '^registry'"

# Pairing: Sunshine's /api/pin as a stand-in (the bats suite's), the client's own words.
SC=/workspace/demo/stubs/sunshine-curl
printf '%s\n' '#!/bin/sh' 'cat >/dev/null; m=GET; for a; do [ "$a" = POST ] && m=POST; done' \
 'case "$m" in GET) printf "%s" "${PENDING:-{\"pairings\": []\}}";; POST) echo "{\"status\": true}";; esac' > /workspace/viz/sunshine-curl.src
STUB="cp /workspace/viz/sunshine-curl.src $SC; chmod +x $SC; mkdir -p ~/.config/gotg/stream/sunshine/credentials; echo c > ~/.config/gotg/stream/sunshine/credentials/cert.pem; export GOTG_SUNSHINE_CURL=$SC"
step pair-none desktop "gotg stream pair 1234" "$STUB; gotg stream pair 1234"
step pair desktop "gotg stream pair 1234" "$STUB; PENDING='{\"pairings\": [{\"id\": \"0123456789abcdef0123456789abcdef\", \"name\": \"pixel-phone\"}]}' gotg stream pair 1234"
step pair-two desktop "gotg stream pair 1234" "$STUB; PENDING='{\"pairings\": [{\"id\": \"0123456789abcdef0123456789abcdef\", \"name\": \"pixel-phone\"}, {\"id\": \"fedcba9876543210fedcba9876543210\", \"name\": \"steamdeck\"}]}' gotg stream pair 1234"
