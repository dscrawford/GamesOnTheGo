# Tenkaichi3Decomp: the native Budokai Tenkaichi 3 port off the BT3 decompilation,
# upstream's Linux release (its CI on Ubuntu 22.04) patched onto nixpkgs. The
# game program finds its .dat and .mem beside /proc/self/exe, so it is not wrapped:
# what it dlopens goes into its RUNPATH instead.
{
  lib,
  stdenv,
  fetchurl,
  unzip,
  autoPatchelfHook,
  SDL3,
  libglvnd,
  vulkan-loader,
  alsa-lib,
  libpulseaudio,
  curl,
}:
stdenv.mkDerivation (finalAttrs: {
  pname = "tenkaichi3";
  version = "0.1.39.6";

  src = fetchurl {
    url =
      "https://github.com/z3xox/Tenkaichi3Decomp/releases/download/"
      + "v${finalAttrs.version}/Tenkaichi3Decomp-linux-x64.zip";
    hash = "sha256-xPVvc+3HVGK9LW7FPH77E0mZjOKomOxrV5rMpYk7MCo=";
  };

  nativeBuildInputs = [
    unzip
    autoPatchelfHook
  ];
  buildInputs = [ SDL3 ];
  # GL and Vulkan by the renderer, sound by miniaudio, libcurl by the online
  # lobby's matchmaking (else it runs `curl`).
  runtimeDependencies = [
    libglvnd
    vulkan-loader
    alsa-lib
    libpulseaudio
    (lib.getLib curl)
  ];

  dontConfigure = true;
  dontBuild = true;

  # lib/ holds its own SDL3, replaced by nixpkgs'. songs/, stages/ and textures/
  # are the player's, made in the state folder.
  installPhase = ''
    runHook preInstall
    share=$out/share/tenkaichi3
    mkdir -p $share $out/bin
    install -m755 Tenkaichi3Decomp Tenkaichi3Decomp-setup $share/
    install -m644 Tenkaichi3Decomp.dat Tenkaichi3Decomp.mem README.txt a11y_es.txt $share/
    cp -r fonts tbo translations mods licenses $share/
    ln -s $share/Tenkaichi3Decomp $out/bin/Tenkaichi3Decomp
    runHook postInstall
  '';

  meta = {
    description = "Native PC port of Dragon Ball Z: Budokai Tenkaichi 3 (PS2)";
    homepage = "https://github.com/z3xox/Tenkaichi3Decomp";
    license = lib.licenses.agpl3Only;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = [ "x86_64-linux" ];
    mainProgram = "Tenkaichi3Decomp";
  };
})
