# The release from build.nix, made to run on Nix's dynamic linker. zig links
# for /lib64/ld-linux-x86-64.so.2 and refuses --dynamic-linker, so setup's
# extractor and the game it links both exited 127 ("not a readable disc",
# then a failed start check). A thin layer, so it does not rebuild the runtime.
{
  lib,
  callPackage,
  runCommand,
  writeShellScript,
  patchelf,
  stdenv,
  sdl3,
}:
let
  release = callPackage ./build.nix { inherit sdl3; };
  shaderTemplate = callPackage ./shader-template.nix { };
  interpreter = "$(cat ${stdenv.cc}/nix-support/dynamic-linker)";

  # The pinned zig, whose links get Nix's interpreter before setup runs them.
  # zig finds its lib/ from the real binary's path, so that one is exec'd.
  zigLink = writeShellScript "zig" ''
    ${release.zig}/zig "$@" || exit
    case "''${1:-}" in cc | c++) ;; *) exit 0 ;; esac
    out="" prev=""
    for a in "$@"; do
      case "$a" in -c | -S | -E | -shared) exit 0 ;; esac
      [ "$prev" = -o ] && out="$a"
      prev="$a"
    done
    [ -n "$out" ] && ${lib.getExe patchelf} --print-interpreter "$out" >/dev/null 2>&1 || exit 0
    exec ${lib.getExe patchelf} --set-interpreter "${interpreter}" "$out"
  '';
  zig = runCommand "zig-${release.zig.name}" { } ''
    mkdir $out
    ln -s ${release.zig}/* $out/
    rm $out/zig
    ln -s ${zigLink} $out/zig
  '';
in
runCommand release.name
  {
    nativeBuildInputs = [ patchelf ];
    inherit (release) version meta;
    passthru = release.passthru // {
      inherit zig shaderTemplate;
      inherit (release) src;
    };
  }
  ''
    mkdir -p $out/share
    cp -rs ${release}/share/wwhd $out/share/wwhd
    chmod -R u+w $out/share/wwhd
    for f in wind-waker-hd tools/bin/wwhd-extract tools/bin/wwhd-rando; do
      rm $out/share/wwhd/$f
      cp ${release}/share/wwhd/$f $out/share/wwhd/$f
      chmod u+w $out/share/wwhd/$f
      patchelf --set-interpreter "${interpreter}" $out/share/wwhd/$f
    done
    # Where setup's shader step looks; without it every shader compiles during play.
    mkdir -p $out/share/wwhd/tools/shadercache
    cp ${shaderTemplate} $out/share/wwhd/tools/shadercache/template.bin
    # Loadable (its usage exits 2): setup runs it before it reads anything.
    rc=0; $out/share/wwhd/tools/bin/wwhd-extract --help >/dev/null || rc=$?; [ "$rc" != 127 ]
  ''
