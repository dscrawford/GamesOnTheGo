# moonlight-web-stream's server: a Moonlight client that hands a GameStream host to a
# browser over WebRTC. Only the server: GOTG's own page (/stream/play) is the client,
# so its TypeScript/wasm frontend is not built. docs/streaming-plan.md, "Browser client".
{
  lib,
  rustPlatform,
  fetchFromGitHub,
}:
rustPlatform.buildRustPackage rec {
  pname = "moonlight-web-stream";
  version = "3.0.2";

  src = fetchFromGitHub {
    owner = "MrCreativ3001";
    repo = "moonlight-web-stream";
    tag = "v${version}";
    hash = "sha256-w3JihrdWsTW7IaElFR5cU695UZZYpdy7ywjLJwvtgi4=";
  };

  cargoLock = {
    lockFile = "${src}/Cargo.lock";
    # A git dependency, pinned by rev in its Cargo.lock; nix's own fetcher takes it.
    allowBuiltinFetchGit = true;
  };

  # Its tests want a frontend build and a network.
  doCheck = false;

  meta = {
    description = "Moonlight server-side client streaming Sunshine/Wolf to a browser over WebRTC";
    homepage = "https://github.com/MrCreativ3001/moonlight-web-stream";
    license = lib.licenses.gpl3Plus;
    mainProgram = "web-server";
  };
}
