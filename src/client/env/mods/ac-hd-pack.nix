# Animal Crossing's HD texture pack: the newest zip beside the disc, unpacked
# once (needs unzip on the environment's path).
_: {
  # `gotg_hd_pack <dir> <stamp>`: <dir> holds the pack, or is gone when the
  # bundle has none. A top-up adds a release beside the last and removes none.
  acHdPack = ''
    gotg_hd_pack() {
      local hd="$1" hd_stamp="$2" hd_zip="" hd_want
      if [ -d "$install/extras" ]; then
        hd_zip="$(find "$install/extras" -maxdepth 1 -type f -name '*.zip' | sort -V | tail -n 1)"
      fi
      if [ -n "$hd_zip" ]; then
        hd_want="$(basename "$hd_zip") $(stat -c %s "$hd_zip")"
        if [ "$(cat "$hd_stamp" 2>/dev/null)" != "$hd_want" ] || [ ! -d "$hd" ]; then
          echo "unpacking the HD texture pack $(basename "$hd_zip"), once" >&2
          rm -rf "$hd" "$hd.new" "$hd_stamp"
          mkdir -p "$hd.new"
          if unzip -q -o "$hd_zip" -d "$hd.new"; then
            mv "$hd.new" "$hd"
            printf '%s' "$hd_want" >"$hd_stamp"
          else
            rm -rf "$hd.new"
            echo "could not unpack $hd_zip; playing with the original textures" >&2
          fi
        fi
      elif [ -e "$hd_stamp" ]; then
        rm -rf "$hd" "$hd_stamp"
      fi
    }
  '';
}
