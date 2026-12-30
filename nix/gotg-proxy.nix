# The GOTG service, from the one workspace venv. deps.default carries no
# third-party packages at all — the internet-facing half stays stdlib-only,
# which is its whole supply-chain posture.
{
  runCommand,
  makeWrapper,
  venv,
  play-patches,
  play-roms,
  play-recipes,
  gotg-runtimes,
}:

runCommand "gotg-proxy-0.5.8"
  {
    nativeBuildInputs = [ makeWrapper ];
    inherit venv;
    passthru.version = "0.5.8";
    meta = {
      description = "The GOTG service: catalog, streams, saves, and the artwork credentials";
      mainProgram = "gotg-proxy";
    };
  }
  ''
    mkdir -p $out/bin
    # The environment files name the ports and variants /ports lists (src/gotg/ports.py).
    makeWrapper $venv/bin/gotg-proxy $out/bin/gotg-proxy \
      --set-default GOTG_ENV_GAMES_DIR ${../src/client/env/games} \
      --set-default GOTG_PLAY_PATCHES_DIR ${play-patches} \
      --set-default GOTG_PLAY_ROMS_DIR ${play-roms} \
      --set-default GOTG_PLAY_RECIPES_DIR ${play-recipes} \
      --set-default GOTG_RUNTIMES_DIR ${gotg-runtimes}
    # The post-deploy checks ride in the same image, so they test what it serves.
    ln -s $venv/bin/gotg-smoke $out/bin/gotg-smoke
  ''
