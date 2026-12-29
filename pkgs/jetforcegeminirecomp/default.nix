# Jet Force Gemini: Recompiled -- the N64Recomp/RT64 static recompilation of
# Jet Force Gemini (US only).
#
# Upstream's portable Linux tarball patched onto nixpkgs' libraries, like
# pkgs/dinotale. See src/client/env/games/n64/usa.jet_force_gemini.nix.
{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  runtimeShell,
  SDL2,
  vulkan-loader,
  freetype,
  dbus,
  zlib,
}:
stdenv.mkDerivation (finalAttrs: {
  pname = "jetforcegeminirecomp";
  version = "1.3.2";

  src = fetchurl {
    url =
      "https://github.com/VibinToast/JetForceGemini-Recompiled/releases/download/"
      + "v${finalAttrs.version}/JFG-${finalAttrs.version}-linux-x86_64-portable.tar.gz";
    hash = "sha256-N/DMXgCnQyqRSkU9QvtFgheFAFELIPbsX1e8MIEZMB0=";
  };

  nativeBuildInputs = [ autoPatchelfHook ];

  buildInputs = [
    SDL2
    stdenv.cc.cc.lib
    vulkan-loader
    freetype
    dbus
    zlib
  ];

  installPhase = ''
    runHook preInstall
    share=$out/share/jetforcegeminirecomp
    mkdir -p $share $out/bin
    cp -r JetForceGeminiRecompiled assets recompcontrollerdb.txt LICENSE $share/
    chmod +x $share/JetForceGeminiRecompiled

    # It chdirs to the folder /proc/self/exe is in and writes its settings,
    # language, logs and saves there, so it runs from a copy in a writable
    # folder: JFG_GAME_DIR, else where upstream's AppImage keeps its data.
    # RT64 dlopens the unversioned libvulkan.so, which autoPatchelf does not see.
    cat >$out/bin/JetForceGeminiRecompiled <<EOF
    #!${runtimeShell}
    set -e
    dir="\''${JFG_GAME_DIR:-\''${XDG_DATA_HOME:-\$HOME/.local/share}/JetForceGeminiRecompiled}"
    mkdir -p "\$dir"
    if [ "\$(cat "\$dir/.gotg-port" 2>/dev/null)" != $share ]; then
      cp -f $share/JetForceGeminiRecompiled "\$dir/.JetForceGeminiRecompiled.new"
      chmod u+wx "\$dir/.JetForceGeminiRecompiled.new"
      mv -f "\$dir/.JetForceGeminiRecompiled.new" "\$dir/JetForceGeminiRecompiled"
      echo $share >"\$dir/.gotg-port"
    fi
    ln -sfn $share/assets "\$dir/assets"
    ln -sfn $share/recompcontrollerdb.txt "\$dir/recompcontrollerdb.txt"
    export LD_LIBRARY_PATH=${
      lib.makeLibraryPath [ vulkan-loader ]
    }\''${LD_LIBRARY_PATH:+:\$LD_LIBRARY_PATH}
    exec "\$dir/JetForceGeminiRecompiled" "\$@"
    EOF
    chmod +x $out/bin/JetForceGeminiRecompiled
    runHook postInstall
  '';

  meta = {
    description = "Static recompilation of Jet Force Gemini on the N64Recomp/RT64 stack";
    homepage = "https://github.com/VibinToast/JetForceGemini-Recompiled";
    # The port's code is GPL-3.0; the recompiled game code in the binary is not.
    license = lib.licenses.unfree; # ROM supplied by the player
    platforms = [ "x86_64-linux" ];
    mainProgram = "JetForceGeminiRecompiled";
  };
})
