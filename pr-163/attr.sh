#!/usr/bin/env bash
# usage: attr.sh <repo> — the client's real env_attr / env_variants for usa.super_smash_bros
repo="$1"
GOTG_LIB="$repo/src/client/lib"; GOTG_ENV_DIR="$repo/src/client/env"
source "$GOTG_LIB/common.sh"; source "$GOTG_LIB/manifest.sh"; source "$GOTG_LIB/env.sh"
game='{"id":"usa.super_smash_bros","platform":"n64"}'
echo '$ env_variants n64 usa.super_smash_bros'
out="$(env_variants n64 usa.super_smash_bros 2>&1)"; echo "${out:-(nothing)}"
echo '$ env_attr usa.super_smash_bros remix    # what `gotg play usa.super_smash_bros remix` builds'
( env_attr "$game" remix ) 2>&1
