#!/usr/bin/env bats
# Per-person tokens from the client's side: claimed once, administered by name.

bats_require_minimum_version 1.5.0

load helper

setup() {
  setup_env
  start_saves_service
}

teardown() { stop_saves_service; }

admin() {
  GOTG_ADMIN_TOKEN="admin-token" gotg admin "$@"
}

invite_code() {
  GOTG_ADMIN_TOKEN="admin-token" run --separate-stderr "$GOTG_BIN" admin invite "$1"
  [ "$status" -eq 0 ] || {
    echo "invite failed: $stderr" >&2
    return 1
  }
  grep -o 'gotgi_[A-Za-z0-9_-]*' <<<"$output" | head -1
}

@test "login --claim exchanges the code and writes the whole api.json" {
  local code
  code="$(invite_code alice-deck)"
  gotg login --claim "$GOTG_SERVICE_URL/claim/$code"
  [ "$status" -eq 0 ]

  [ "$(jq -r .url "$GOTG_CONFIG_DIR/api.json")" = "$GOTG_SERVICE_URL" ]
  [ "$(jq -r .name "$GOTG_CONFIG_DIR/api.json")" = "alice-deck" ]
  [[ "$(jq -r .token "$GOTG_CONFIG_DIR/api.json")" == gotg_* ]]
  [ "$(stat -c '%a' "$GOTG_CONFIG_DIR/api.json")" = "600" ]

  # The claimed token really authenticates.
  gotg saves status
  [ "$status" -eq 0 ]
}

@test "the minted token fits the charset login itself enforces" {
  local code
  code="$(invite_code judy)"
  gotg login --claim "$GOTG_SERVICE_URL/claim/$code"
  [[ "$(jq -r .token "$GOTG_CONFIG_DIR/api.json")" =~ ^[A-Za-z0-9._~+/=-]+$ ]]
}

@test "a claim url with a trailing slash still derives the base url" {
  local code
  code="$(invite_code bob)"
  gotg login --claim "$GOTG_SERVICE_URL/claim/$code/"
  [ "$status" -eq 0 ]
  [ "$(jq -r .url "$GOTG_CONFIG_DIR/api.json")" = "$GOTG_SERVICE_URL" ]
}

@test "a reused claim link says whose fault it is not" {
  local code
  code="$(invite_code carol)"
  gotg login --claim "$GOTG_SERVICE_URL/claim/$code"
  [ "$status" -eq 0 ]

  gotg login --claim "$GOTG_SERVICE_URL/claim/$code"
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"already used or has expired"* ]]
}

@test "a bogus claim url is an error, not a written config" {
  rm -f "$GOTG_CONFIG_DIR/api.json"
  gotg login --claim "$GOTG_SERVICE_URL/claim/gotgi_nothing"
  [ "$status" -ne 0 ]
  [ ! -e "$GOTG_CONFIG_DIR/api.json" ]
}

@test "admin lists what it minted and revokes by name" {
  local code
  code="$(invite_code dave)"
  gotg login --claim "$GOTG_SERVICE_URL/claim/$code"

  admin tokens
  [ "$status" -eq 0 ]
  [[ "$output" == *"dave"* ]]
  [[ "$output" == *"gotg_…"* ]]

  gotg refresh
  [ "$status" -eq 0 ]

  admin revoke dave
  [ "$status" -eq 0 ]

  # A built env, so the pull actually calls home — and dies on the 401.
  fake_env env-snes '["saves/**"]'
  gotg saves pull --all
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"revoked or expired"* ]]
}

@test "admin without its token says where to find it" {
  run --separate-stderr env -u GOTG_ADMIN_TOKEN "$GOTG_BIN" admin tokens
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"GOTG_ADMIN_TOKEN"* ]]
}

@test "admin help names its commands" {
  gotg admin --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"invite"* ]]
  [[ "$output" == *"revoke"* ]]
  [[ "$output" == *"tokens"* ]]
}

@test "login --claim merges into an existing api.json instead of rewriting it" {
  mkdir -p "$GOTG_CONFIG_DIR"
  chmod 700 "$GOTG_CONFIG_DIR"
  jq -n --arg url "$GOTG_SERVICE_URL" \
    '{url: $url, token: "test-token", steamgriddb_base: "kept-field"}' \
    >"$GOTG_CONFIG_DIR/api.json"
  chmod 600 "$GOTG_CONFIG_DIR/api.json"

  local code
  code="$(invite_code erin-deck)"
  gotg login --claim "$GOTG_SERVICE_URL/claim/$code"
  [ "$status" -eq 0 ]

  [ "$(jq -r .steamgriddb_base "$GOTG_CONFIG_DIR/api.json")" = "kept-field" ]
  [ "$(jq -r .name "$GOTG_CONFIG_DIR/api.json")" = "erin-deck" ]
  [[ "$(jq -r .token "$GOTG_CONFIG_DIR/api.json")" == gotg_* ]]
  [ "$(stat -c '%a' "$GOTG_CONFIG_DIR/api.json")" = "600" ]
}

@test "a claim url with query junk still claims and derives the base url" {
  local code
  code="$(invite_code hank)"
  gotg login --claim "$GOTG_SERVICE_URL/claim/$code?utm_source=chat"
  [ "$status" -eq 0 ]
  [ "$(jq -r .url "$GOTG_CONFIG_DIR/api.json")" = "$GOTG_SERVICE_URL" ]
}

@test "a link whose code is not a code is refused before the network" {
  rm -f "$GOTG_CONFIG_DIR/api.json"
  gotg login --claim "$GOTG_SERVICE_URL/claim/gotgi_short"
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"not a claim url"* ]]
  [ ! -e "$GOTG_CONFIG_DIR/api.json" ]
}

@test "a cleartext claim link is refused before anything is sent" {
  rm -f "$GOTG_CONFIG_DIR/api.json"
  gotg login --claim "http://gotg.example.com/claim/gotgi_$(printf 'a%.0s' {1..43})"
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"hands the token to the network"* ]]
  [ ! -e "$GOTG_CONFIG_DIR/api.json" ]
}

@test "a failed claim leaves no reply file behind" {
  # A private TMPDIR: the suite runs in parallel, and a shared one counts
  # other tests' files. The reply holds the minted token, and a `die` must
  # not leave it in /tmp.
  local scratch="$BATS_TEST_TMPDIR/claim-scratch"
  mkdir -p "$scratch"
  TMPDIR="$scratch" gotg login --claim "$GOTG_SERVICE_URL/claim/gotgi_$(printf 'b%.0s' {1..43})"
  [ "$status" -ne 0 ]
  [ -z "$(ls -A "$scratch")" ]
}

@test "admin invite --ttl takes 1-999 whole days and nothing else" {
  local bad
  for bad in 0 -1 abc 1000 1.5 ""; do
    admin invite kate --ttl "$bad"
    [ "$status" -ne 0 ]
    [[ "$stderr" == *"1-999"* ]]
  done
  admin invite kate --ttl
  [ "$status" -ne 0 ]

  admin invite kate --ttl 30
  [ "$status" -eq 0 ]
  [[ "$output" == *"/claim/gotgi_"* ]]
  [[ "$stderr" == *"30 day(s)"* ]]
}

@test "an invite for a user alone gives an install link, and the machine names the token" {
  admin invite --user alice
  [ "$status" -eq 0 ]
  [[ "$output" == *"$GOTG_SERVICE_URL/install#gotgi_"* ]]
  local code
  code="$(grep -o 'gotgi_[A-Za-z0-9_-]*' <<<"$output" | head -1)"

  # With nobody to ask for the name, the claim stops, and spends nothing.
  gotg login --claim "$GOTG_SERVICE_URL/claim/$code" </dev/null
  [ "$status" -ne 0 ]
  [ ! -f "$GOTG_CONFIG_DIR/api.json" ]

  gotg login --claim "$GOTG_SERVICE_URL/claim/$code" --machine deck
  [ "$status" -eq 0 ]
  [ "$(jq -r .name "$GOTG_CONFIG_DIR/api.json")" = "alice-deck" ]
}

@test "admin invite wants a name or a user" {
  admin invite
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"usage: gotg admin invite"* ]]
}

@test "admin reaches the url in api.json before GOTG_SERVICE_URL" {
  write_api_config
  run --separate-stderr env GOTG_ADMIN_TOKEN="admin-token" \
    GOTG_SERVICE_URL="http://127.0.0.1:1" "$GOTG_BIN" admin tokens
  [ "$status" -eq 0 ]
  [[ "$output" == *"NAME"* ]]
}

@test "saves status reports a refused token as a fact, not a failure" {
  fake_env env-snes '["saves/**"]'
  write_api_config "gotg_bogus"
  gotg saves status --all
  [ "$status" -eq 0 ]
  [[ "$output" == *"token refused"* ]]
  [[ "$output" == *"gotg login"* ]]
}

@test "setup's probe catches a token revoked since login" {
  local code
  code="$(invite_code eve)"
  gotg login --claim "$GOTG_SERVICE_URL/claim/$code"
  [ "$status" -eq 0 ]
  admin revoke eve
  [ "$status" -eq 0 ]

  gotg saves setup
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"revoked or expired"* ]]
}

@test "a refused token cannot stop a launch: the pre-play sync shrugs" {
  load_client_libs
  # shellcheck source=/dev/null
  source "$GOTG_LIB/cmd-saves.sh"
  saves_tmp_init
  fake_env env-snes '["saves/**"]'
  write_api_config "gotg_bogus"
  run saves_sync_auto env-snes
  [ "$status" -eq 0 ]
}

@test "two devices of one user share saves; another user sees none" {
  local c1 c2 c3
  c1="$(invite_code walt-desktop)"
  c2="$(invite_code walt-deck)"
  c3="$(invite_code skyler-deck)"

  # Push as walt's desktop.
  gotg login --claim "$GOTG_SERVICE_URL/claim/$c1"
  fake_env env-snes '["saves/**"]'
  mkdir -p "$GOTG_STATE_DIR/env/env-snes/saves"
  printf 'walt progress' >"$GOTG_STATE_DIR/env/env-snes/saves/game.srm"
  gotg saves push env-snes
  [ "$status" -eq 0 ]

  # Walt's deck sees the head; skyler does not.
  gotg login --claim "$GOTG_SERVICE_URL/claim/$c2"
  gotg saves status env-snes
  [ "$status" -eq 0 ]
  [[ "$output$stderr" != *"nothing has been pushed"* ]]

  gotg login --claim "$GOTG_SERVICE_URL/claim/$c3"
  gotg saves status env-snes
  [ "$status" -eq 0 ]
  [[ "$output$stderr" == *"nothing"* ]]
}

# --- the token for Nix ------------------------------------------------------
#
# A library flake pins the catalog as an input, and Nix authenticates a fetch
# only through a netrc file. So login keeps one beside api.json, and points
# the user's Nix at it -- unless Nix already has a netrc, whose other
# credentials a second file would hide.

nix_conf() { printf '%s/nix/nix.conf' "${XDG_CONFIG_HOME:-$HOME/.config}"; }

@test "login keeps a netrc for the server's host, private" {
  export GOTG_SYSTEM_NETRC="$TEST_TMP/no-system-netrc"
  local code
  code="$(invite_code alice-deck)"
  gotg login --claim "$GOTG_SERVICE_URL/claim/$code"
  [ "$status" -eq 0 ]
  local netrc="$GOTG_CONFIG_DIR/netrc" token
  token="$(jq -r .token "$GOTG_CONFIG_DIR/api.json")"
  [ "$(stat -c '%a' "$netrc")" = 600 ]
  grep -qx "machine 127.0.0.1 login gotg password $token" "$netrc"
}

@test "login points Nix at it when Nix has no netrc of its own" {
  export GOTG_SYSTEM_NETRC="$TEST_TMP/no-system-netrc"
  local code
  code="$(invite_code alice-deck)"
  gotg login --claim "$GOTG_SERVICE_URL/claim/$code"
  [ "$status" -eq 0 ]
  grep -qx "netrc-file = $GOTG_CONFIG_DIR/netrc" "$(nix_conf)"
  # Twice is still one line.
  code="$(invite_code alice-deck2)"
  gotg login --claim "$GOTG_SERVICE_URL/claim/$code"
  [ "$(grep -c '^netrc-file' "$(nix_conf)")" = 1 ]
}

@test "login adds its line to a netrc Nix already reads, keeping the rest" {
  # Without it a plain `nix flake update` 401s on /source: Nix reads that
  # file, not ours.
  export GOTG_SYSTEM_NETRC="$TEST_TMP/no-system-netrc"
  local theirs="$TEST_TMP/their-netrc" code token
  printf 'machine cache.example login me password secret\nmachine 127.0.0.1 login gotg password stale\n' >"$theirs"
  mkdir -p "$(dirname "$(nix_conf)")"
  printf 'netrc-file = %s\n' "$theirs" >"$(nix_conf)"
  code="$(invite_code alice-deck)"
  gotg login --claim "$GOTG_SERVICE_URL/claim/$code"
  [ "$status" -eq 0 ]
  token="$(jq -r .token "$GOTG_CONFIG_DIR/api.json")"
  [ "$(grep '^netrc-file' "$(nix_conf)")" = "netrc-file = $theirs" ]
  grep -qx "machine cache.example login me password secret" "$theirs"
  grep -qx "machine 127.0.0.1 login gotg password $token" "$theirs"
  [ "$(grep -c '^machine 127.0.0.1 ' "$theirs")" = 1 ]
  [ "$(stat -c '%a' "$theirs")" = 600 ]
  [[ "$stderr" != *"$token"* ]]
}

@test "a system netrc login can't write: this user's Nix gets ours, with what it may read" {
  # A link, as NixOS's environment.etc makes /etc/nix/netrc: somebody's
  # generated file, left as it is. A flake input is fetched as this user, so
  # without ours a plain `nix flake update` 401s on /source.
  printf 'machine cache.example password secret\nmachine 127.0.0.1 login gotg password stale\n' >"$TEST_TMP/generated-netrc"
  export GOTG_SYSTEM_NETRC="$TEST_TMP/system-netrc"
  ln -s "$TEST_TMP/generated-netrc" "$GOTG_SYSTEM_NETRC"
  local code token
  code="$(invite_code alice-deck)"
  gotg login --claim "$GOTG_SERVICE_URL/claim/$code"
  [ "$status" -eq 0 ]
  token="$(jq -r .token "$GOTG_CONFIG_DIR/api.json")"
  [ "$(cat "$TEST_TMP/generated-netrc")" = "$(printf 'machine cache.example password secret\nmachine 127.0.0.1 login gotg password stale')" ]
  grep -qx "netrc-file = $GOTG_CONFIG_DIR/netrc" "$(nix_conf)"
  grep -qx "machine cache.example password secret" "$GOTG_CONFIG_DIR/netrc"
  grep -qx "machine 127.0.0.1 login gotg password $token" "$GOTG_CONFIG_DIR/netrc"
  [ "$(grep -c '^machine 127.0.0.1 ' "$GOTG_CONFIG_DIR/netrc")" = 1 ]
  [[ "$stderr" != *"$token"* ]]
}

@test "login reads its own netrc as entries: a multi-line one keeps every host whole" {
  export GOTG_SYSTEM_NETRC="$TEST_TMP/no-system-netrc"
  mkdir -p "$GOTG_CONFIG_DIR"
  printf 'machine cache.example\n  login me\n  password secret\nmachine 127.0.0.1\n  login gotg\n  password stale\n' >"$GOTG_CONFIG_DIR/netrc"
  local code token
  code="$(invite_code alice-deck)"
  gotg login --claim "$GOTG_SERVICE_URL/claim/$code"
  [ "$status" -eq 0 ]
  token="$(jq -r .token "$GOTG_CONFIG_DIR/api.json")"
  [ "$(cat "$GOTG_CONFIG_DIR/netrc")" = "machine cache.example login me password secret
machine 127.0.0.1 login gotg password $token" ]
}

@test "a multi-line netrc Nix reads that isn't ours is left as it is, and the line said" {
  # Rewriting somebody's own file one entry per line would change more than
  # this host's entry.
  export GOTG_SYSTEM_NETRC="$TEST_TMP/no-system-netrc"
  local theirs="$TEST_TMP/their-netrc" code before
  printf 'machine cache.example\n  login me\n  password secret\n' >"$theirs"
  before="$(cat "$theirs")"
  mkdir -p "$(dirname "$(nix_conf)")"
  printf 'netrc-file = %s\n' "$theirs" >"$(nix_conf)"
  code="$(invite_code alice-deck)"
  gotg login --claim "$GOTG_SERVICE_URL/claim/$code"
  [ "$status" -eq 0 ]
  [ "$(cat "$theirs")" = "$before" ]
  [[ "$stderr" == *"machine 127.0.0.1 login gotg password <the token in"* ]]
}

@test "root's readable netrc is copied by entry: hosts sharing a login keep theirs" {
  printf 'machine a.example\n  login me\n  password one\nmachine b.example\n  login me\n  password two\n' >"$TEST_TMP/generated-netrc"
  export GOTG_SYSTEM_NETRC="$TEST_TMP/system-netrc"
  ln -s "$TEST_TMP/generated-netrc" "$GOTG_SYSTEM_NETRC"
  local code
  code="$(invite_code alice-deck)"
  gotg login --claim "$GOTG_SERVICE_URL/claim/$code"
  [ "$status" -eq 0 ]
  grep -qx "machine a.example login me password one" "$GOTG_CONFIG_DIR/netrc"
  grep -qx "machine b.example login me password two" "$GOTG_CONFIG_DIR/netrc"
}

@test "a nix.conf naming our netrc its own way is ours: nothing said, nothing added" {
  # Home Manager's nix.conf on the desktop names it; any spelling of the
  # same file is the case login is already done for.
  export GOTG_SYSTEM_NETRC="$TEST_TMP/no-system-netrc"
  mkdir -p "$(dirname "$(nix_conf)")" "$GOTG_CONFIG_DIR"
  ln -s "$GOTG_CONFIG_DIR" "$TEST_TMP/linked-config"
  printf 'netrc-file = %s\n' "$TEST_TMP/linked-config/netrc" >"$(nix_conf)"
  printf '# kept\nmachine cache.example login me password secret\n' >"$GOTG_CONFIG_DIR/netrc"
  local code
  code="$(invite_code alice-deck)"
  gotg login --claim "$GOTG_SERVICE_URL/claim/$code"
  [ "$status" -eq 0 ]
  [ "$(cat "$(nix_conf)")" = "netrc-file = $TEST_TMP/linked-config/netrc" ]
  [[ "$stderr" != *"Nix reads its netrc"* ]]
  [ "$(head -n1 "$GOTG_CONFIG_DIR/netrc")" = "# kept" ]
  grep -qx "machine cache.example login me password secret" "$GOTG_CONFIG_DIR/netrc"
  grep -q "^machine 127.0.0.1 login gotg password " "$GOTG_CONFIG_DIR/netrc"
}

@test "a netrc-file already set for this user is not overridden" {
  export GOTG_SYSTEM_NETRC="$TEST_TMP/no-system-netrc"
  mkdir -p "$(dirname "$(nix_conf)")"
  printf 'netrc-file = /somewhere/else\n' >"$(nix_conf)"
  local code
  code="$(invite_code alice-deck)"
  gotg login --claim "$GOTG_SERVICE_URL/claim/$code"
  [ "$status" -eq 0 ]
  [ "$(grep '^netrc-file' "$(nix_conf)")" = "netrc-file = /somewhere/else" ]
  [[ "$stderr" == *"/somewhere/else"* ]]
}

@test "root's netrc, unreadable, and a daemon that trusts us: says how to keep root's hosts" {
  # A trusted user's netrc-file reaches the daemon too, whose substituters
  # had root's lines; ours lacks them until they're copied over.
  [[ "$(id -u)" != 0 ]] || skip "root reads any netrc"
  export GOTG_SYSTEM_NETRC="$TEST_TMP/system-netrc"
  printf 'machine cache.example password secret\n' >"$GOTG_SYSTEM_NETRC"
  chmod 000 "$GOTG_SYSTEM_NETRC"
  mkdir -p "$TEST_TMP/bin"
  {
    printf '#!%s\n' "$(command -v bash)"
    printf '%s\n' '[ "$1 $2" = "store info" ] && echo "{\"trusted\":true}"'
  } >"$TEST_TMP/bin/nix"
  chmod +x "$TEST_TMP/bin/nix"
  local code
  code="$(invite_code alice-deck)"
  GOTG_NIX="$TEST_TMP/bin/nix" gotg login --claim "$GOTG_SERVICE_URL/claim/$code"
  [ "$status" -eq 0 ]
  grep -qx "netrc-file = $GOTG_CONFIG_DIR/netrc" "$(nix_conf)"
  ! grep -q "cache.example" "$GOTG_CONFIG_DIR/netrc"
  [[ "$stderr" == *"sudo cat $GOTG_SYSTEM_NETRC >>$GOTG_CONFIG_DIR/netrc"* ]]
}

@test "a nix.conf Home Manager owns is left alone, and the setting is said" {
  # A symlink into the read-only store: appending to it failed the login
  # after the claim was spent and the token saved.
  export GOTG_SYSTEM_NETRC="$TEST_TMP/no-system-netrc"
  mkdir -p "$(dirname "$(nix_conf)")"
  printf 'experimental-features = nix-command flakes\n' >"$TEST_TMP/hm-nix.conf"
  chmod 444 "$TEST_TMP/hm-nix.conf"
  ln -s "$TEST_TMP/hm-nix.conf" "$(nix_conf)"
  local code
  code="$(invite_code alice-deck)"
  gotg login --claim "$GOTG_SERVICE_URL/claim/$code"
  [ "$status" -eq 0 ]
  ! grep -q '^netrc-file' "$TEST_TMP/hm-nix.conf"
  [[ "$stderr" == *"netrc-file = $GOTG_CONFIG_DIR/netrc"* ]]
  [[ "$stderr" != *"$(jq -r .token "$GOTG_CONFIG_DIR/api.json")"* ]]
}

@test "login --server takes the url from the library, and asks only for the token" {
  # `nix run <library>#login`: the library knows its server, so the one
  # question left is the token. No terminal, no zenity: the token is read
  # from stdin, which is how a script hands one over.
  export GOTG_SYSTEM_NETRC="$TEST_TMP/no-system-netrc" GOTG_NO_DIALOG=1
  local code token
  code="$(invite_code alice-deck)"
  gotg login --claim "$GOTG_SERVICE_URL/claim/$code"
  token="$(jq -r .token "$GOTG_CONFIG_DIR/api.json")"
  rm -f "$GOTG_CONFIG_DIR/api.json"
  run --separate-stderr bash -c "printf '%s\n' '$token' | '$GOTG_BIN' login --server '$GOTG_SERVICE_URL/'"
  [ "$status" -eq 0 ]
  [ "$(jq -r .url "$GOTG_CONFIG_DIR/api.json")" = "$GOTG_SERVICE_URL" ]
  [ "$(jq -r .token "$GOTG_CONFIG_DIR/api.json")" = "$token" ]
  [[ "$stderr" != *"service URL"* ]]
}

# --- administration on the tailnet's listener ----------------------------------

@test "with administration on its own listener, the CLI goes there and the claim link stays public" {
  stop_saves_service
  SERVICE_SPLIT_ADMIN=1 start_saves_service
  write_api_config
  GOTG_ADMIN_URL="http://127.0.0.1:$SERVICE_ADMIN_PORT" admin invite erin-deck
  [ "$status" -eq 0 ]
  [[ "$output" == "$GOTG_SERVICE_URL/claim/gotgi_"* ]]
  # api.json's admin_url does the same, for a machine that administers often.
  jq --arg a "http://127.0.0.1:$SERVICE_ADMIN_PORT" '. + {admin_url: $a}' "$GOTG_CONFIG_DIR/api.json" \
    >"$GOTG_CONFIG_DIR/api.json.tmp" && mv "$GOTG_CONFIG_DIR/api.json.tmp" "$GOTG_CONFIG_DIR/api.json"
  admin tokens
  [ "$status" -eq 0 ]
}

@test "the public listener tells a CLI pointed at it where administration went" {
  stop_saves_service
  SERVICE_SPLIT_ADMIN=1 start_saves_service
  write_api_config
  admin tokens
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"404"* ]]
  [[ "$stderr" == *"http://127.0.0.1:$SERVICE_ADMIN_PORT/admin/"* ]]
}
