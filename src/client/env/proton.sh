# The Proton an Xbox Series launch hands umu (embedded by its preLaunch).
# GOTG_PROTON: experimental (Steam's, else GE) | ge | <dir> | a name umu knows.

# Proton Experimental's directory in the first Steam library that has it.
gotg_proton_experimental() {
  local root vdf line lib
  local roots=("$HOME/.local/share/Steam" "$HOME/.steam/steam" "$HOME/.var/app/com.valvesoftware.Steam/data/Steam")
  [ -z "${GOTG_STEAM_ROOT:-}" ] || roots=("$GOTG_STEAM_ROOT")
  local libs=()
  for root in "${roots[@]}"; do
    libs+=("$root")
    vdf="$root/steamapps/libraryfolders.vdf"
    [ -f "$vdf" ] || continue
    while IFS= read -r line || [ -n "$line" ]; do
      if [[ "$line" =~ ^[[:space:]]*\"path\"[[:space:]]+\"(.*)\"[[:space:]]*$ ]]; then
        lib="${BASH_REMATCH[1]}"
        libs+=("${lib//\\\\/\\}")
      fi
    done <"$vdf"
  done
  for lib in "${libs[@]}"; do
    if [ -f "$lib/steamapps/common/Proton - Experimental/proton" ]; then
      printf '%s\n' "$lib/steamapps/common/Proton - Experimental"
      return 0
    fi
  done
  return 1
}

# usage: gotg_proton_pick <default: experimental | ge>
gotg_proton_pick() {
  local want="${GOTG_PROTON:-$1}" found="" name version=""
  case "$want" in
    ge) name="GE-Proton (pinned)" ;;
    experimental)
      if found="$(gotg_proton_experimental)"; then
        PROTONPATH="$found"
        name="Proton Experimental"
      else
        name="GE-Proton (pinned; no Proton Experimental in Steam's libraries)"
      fi
      ;;
    /*)
      if [ ! -f "$want/proton" ]; then
        printf 'gotg: GOTG_PROTON=%s has no proton script\n' "$want" >&2
        return 1
      fi
      PROTONPATH="$want"
      name="Proton at GOTG_PROTON"
      ;;
    *)
      PROTONPATH="$want"
      name="$want (umu fetches it)"
      ;;
  esac
  export PROTONPATH
  if [ -f "$PROTONPATH/version" ]; then read -r version <"$PROTONPATH/version" || true; fi
  printf 'gotg: Proton: %s, %s%s\n' "$name" "$PROTONPATH" "${version:+ (version $version)}" >&2
}
