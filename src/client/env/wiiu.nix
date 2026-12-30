# Wii U — cemu. It wants the .rpx inside a decrypted title rather than the
# directory itself, which is what the `target` glob in data/overrides.json picks
# out before the ROM ever reaches this wrapper.
{ pkgs, ... }:
{
  emulator = pkgs.cemu;
  bin = "cemu";

  # Not generated bindings — Cemu's profile is a mapping table somebody made in
  # its settings screen, and it stays theirs. What the client writes is the one
  # flag that screen leaves off: <motion>, for a pad SDL says has a gyro. See
  # pads-cemu.sh.
  padEmulator = "cemu";
  args = [
    "-g"
    "{target}"
  ];

  # A .wux is encrypted: Cemu needs the common key and that disc's key, all in
  # one keys.txt. The server's lands in {state}; preLaunch adds it to Cemu's own.
  keys = {
    into = "keys";
    files = [ "keys.txt" ];
  };

  # Cemu reads keys.txt from its data directory, which is the person's own: this
  # environment does not isolate. Keys already there, its example line included,
  # stay; a key is added once, however it was spelled.
  preLaunch = ''
    if [ -s "$state/keys/keys.txt" ]; then
      cemu_keys="''${XDG_DATA_HOME:-$HOME/.local/share}/Cemu/keys.txt"
      mkdir -p "$(dirname "$cemu_keys")"
      touch "$cemu_keys"
      chmod 600 "$cemu_keys"
      cemu_new="$(mktemp)"
      ${pkgs.gawk}/bin/awk '
        function key(s) { sub(/[#;].*/, "", s); gsub(/[ \t\r_-]/, "", s); return tolower(s) }
        FILENAME == ARGV[1] { have[key($0)] = 1; next }
        length(key($0)) == 32 && !(key($0) in have) { print; have[key($0)] = 1 }
      ' "$cemu_keys" "$state/keys/keys.txt" >"$cemu_new"
      cat "$cemu_new" >>"$cemu_keys"
      rm -f "$cemu_new"
    fi
  '';
}
