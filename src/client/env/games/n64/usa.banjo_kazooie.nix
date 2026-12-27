# Banjo-Kazooie on Banjo: Recompiled, the N64Recomp/RT64 static recompilation, in place of ares.
#
# The port accepts the USA 1.0 ROM alone (XXH3 1b67585d56e07f8c); Rev 1
# (usa.banjo_kazooie_rev1) is refused, so that entry stays on ares. The catalog
# carries this one as a bare .z64, so no unzip override: it is placed as is.
{
  pkgs,
  lib,
  helpers,
  gotgPkgs,
  ...
}:
helpers.recompPort {
  emulator = gotgPkgs.banjorecomp;
  bin = "BanjoRecompiled";
  dir = "BanjoRecompiled";
}
// {
  preLaunch = ''
    export HOME="$state"
    ${helpers.recompControls "BanjoRecompiled"}
    config="$state/.config/BanjoRecompiled"
    mkdir -p "$config/mods"

    # Named after upstream's game_id (`bk.n64.us.1.0`), not the mod id `bk`, so
    # the launcher finds it and never opens its picker. A copy, because the
    # port deletes a stored ROM whose hash does not match.
    if [ ! -f "$config/bk.n64.us.1.0.z64" ]; then
      echo "first run: handing the port its copy of the ROM" >&2
      cp -f "$target" "$config/bk.n64.us.1.0.z64"
    fi
  '';
}
