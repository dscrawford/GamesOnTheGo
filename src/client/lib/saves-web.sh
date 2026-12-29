# shellcheck shell=bash
# The browser player's saves kept in step with this machine's where both run
# one libretro core (docs/browser-play.md, "Saves").

# Same core in the browser (play_systems.json) and in RetroArch here.
SAVES_WEB_PLATFORMS=" nes snes gb gbc gba genesis "

saves_web_srm() { "${GOTG_PYTHON:-python3}" -I "${GOTG_ARES_SRM:-$GOTG_ROOT/env/emulators/ares-srm.py}" "$@"; }

saves_web_dir() { printf '%s/web' "$(env_state_dir "$(saves_owner "$1")")"; }

# The browser's attr for a game, as play_page.save_attr names it; 1 for a
# platform whose browser core is not this machine's.
saves_web_attr() {
  local platform="$1" id="$2" variant="${3:-}"
  [[ "$SAVES_WEB_PLATFORMS" == *" $platform "* ]] || return 1
  # play_page.py: the variant with _ as -, the id with . as _.
  printf 'env-web-%s-%s%s' "$platform" "${id//./_}" "${variant:+-${variant//_/-}}"
}

# The browser's head into <web dir>/<attr>.srm and .head.json, when it moved.
# Never fatal: a launch goes on with what is here.
saves_web_pull() {
  local attr="$1" web="$2" dir meta hash rc=0 got bundle
  saves_have_remote || return 0
  dir="$(saves_web_dir "$attr")"
  meta="$(store_meta "$web")" || rc=$?
  ((rc != 1)) || return 0
  ((rc == 0)) || {
    warn "$web: could not ask the service for the browser's save"
    return 0
  }
  hash="$(jq -r '.hash // empty' <<<"$meta")"
  [[ -n "$hash" && "$hash" != "$(jq -r '.web_hash // empty' "$dir/$web.json" 2>/dev/null)" ]] || return 0
  [[ "$hash" != "$(jq -r '.hash // empty' "$dir/$web.head.json" 2>/dev/null)" ]] || return 0

  bundle="$(saves_tmp)/$web.json"
  got="$(store_retrieve "$web" "$bundle")" || {
    warn "$web: could not fetch the browser's save"
    return 0
  }
  [[ "$(saves_hash "$bundle")" == "${got#* }" ]] || {
    warn "$web: the browser's save came back with the wrong hash; not used"
    return 0
  }
  mkdir -p "$dir"
  jq -r '.files["save.srm"] // empty' "$bundle" | base64 -d >"$dir/$web.srm.part" 2>/dev/null &&
    [[ -s "$dir/$web.srm.part" ]] || {
    rm -f "$dir/$web.srm.part"
    return 0
  }
  mv -f "$dir/$web.srm.part" "$dir/$web.srm"
  jq -c '{hash, written_at, device}' <<<"$meta" >"$dir/$web.head.json"
  log "$web: the browser's save of $(jq -r '.written_at // "?"' <<<"$meta") is here"
}

# This machine's save to every browser attr linked from its save set. No
# state.bin: a browser state from before this save would load over it.
saves_web_push() {
  local attr="$1" dir link web srm bundle meta rc
  saves_have_remote || return 0
  dir="$(saves_web_dir "$attr")"
  [[ -d "$dir" ]] || return 0
  for link in "$dir"/env-web-*.json; do
    [[ -f "$link" && "$link" != *.head.json ]] || continue
    web="${link##*/}"
    web="${web%.json}"
    srm="$(saves_tmp)/$web.srm"
    rc=0
    saves_web_srm web-out "$dir" "$web" "$srm" || rc=$?
    ((rc == 0)) || continue
    bundle="$(saves_tmp)/$web.push.json"
    jq -nc --rawfile b <(base64 -w0 "$srm") '{version: 1, files: {"save.srm": $b}}' >"$bundle"
    rc=0
    meta="$(store_save "$web" "$bundle" "$(jq -r '.web_hash // empty' "$link")")" || rc=$?
    case "$rc" in
      0)
        saves_web_srm web-pushed "$dir" "$web" "$(saves_hash "$srm")" "$(jq -r '.hash' <<<"$meta")"
        log "$web: pushed for the browser"
        ;;
      2) warn "$web: the browser has a save this machine has not seen; the next launch here takes the newer" ;;
      *) warn "$web: could not push for the browser" ;;
    esac
  done
}
