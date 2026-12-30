# The release from build.nix, with its two tools and setup's GUI pointed at
# Nix's dynamic linker. zig links them for /lib64/ld-linux-x86-64.so.2, which
# is not on NixOS, and setup reads wwhd-extract's exit 127 as "not a readable
# Wii U disc image". Done here, over a symlinked copy, so a change to it does
# not rebuild the hour-long runtime.
{
  callPackage,
  runCommand,
  patchelf,
  stdenv,
  sdl3,
}:
let
  release = callPackage ./build.nix { inherit sdl3; };
in
runCommand release.name
  {
    nativeBuildInputs = [ patchelf ];
    inherit (release) version passthru meta;
  }
  ''
    mkdir -p $out/share
    cp -rs ${release}/share/wwhd $out/share/wwhd
    chmod -R u+w $out/share/wwhd
    for f in wind-waker-hd tools/bin/wwhd-extract tools/bin/wwhd-rando; do
      rm $out/share/wwhd/$f
      cp ${release}/share/wwhd/$f $out/share/wwhd/$f
      chmod u+w $out/share/wwhd/$f
      patchelf --set-interpreter "$(cat ${stdenv.cc}/nix-support/dynamic-linker)" $out/share/wwhd/$f
    done
    # Loadable (its usage exits 2): setup runs it before it reads anything.
    rc=0; $out/share/wwhd/tools/bin/wwhd-extract --help >/dev/null || rc=$?; [ "$rc" != 127 ]
  ''
