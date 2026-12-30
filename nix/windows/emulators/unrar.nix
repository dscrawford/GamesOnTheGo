# UnRAR for Windows, cross-built from nixpkgs' unrar: what gotg.exe unpacks a
# scene_archive dump with (rars.rs), the same program unrarTree runs on Linux.
{ pkgsCross, runCommand }:
let
  unrar = pkgsCross.mingwW64.unrar.overrideAttrs (old: {
    # mingw's headers are lower case, and the case matters on Linux.
    postPatch = old.postPatch + ''
      find . -name '*.?pp' -exec sed -E -i 's/#include <([A-Za-z0-9_]+)\.h>/#include <\L\1.h>/' {} +
    '';
    # The exe alone, static, with the Windows-only sources the Unix makefile leaves out.
    buildPhase = ''
      runHook preBuild
      make -C unrar -j$NIX_BUILD_CORES LDFLAGS=-static STRIP=true \
        UNRAR_OBJ="filestr.o recvol.o rs.o scantree.o qopen.o isnt.o motw.o" \
        LIBS="-lpowrprof -lole32 -loleaut32 -luuid -lshell32 -ladvapi32 -lwbemuuid -lshlwapi"
      runHook postBuild
    '';
    installPhase = ''
      runHook preInstall
      install -Dm755 unrar/unrar.exe $out/bin/unrar.exe
      install -Dm644 unrar/license.txt -t $out/share/doc/unrar/
      mkdir -p $dev
      runHook postInstall
    '';
  });
in
runCommand "unrar-windows-x64-${unrar.version}"
  {
    passthru = {
      inherit (unrar) version;
      exe = "UnRAR.exe";
    };
  }
  ''
    mkdir $out
    cp ${unrar}/bin/unrar.exe $out/UnRAR.exe
    cp ${unrar}/share/doc/unrar/license.txt $out/
  ''
