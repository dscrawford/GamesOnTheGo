# Xbox Series -- larp, a Windows program its own run.sh starts under Proton.
# {target} is the dump's directory; run.sh finds the executable in it.
{ pkgs, gotgPkgs, helpers, ... }:
{
  emulator = gotgPkgs.larp;
  bin = "larp";
  isolate = true;
  # Settings are the F10 menu in the game.
  configurable = false;
  # The directory comes before any larp flag with a value: run.sh takes the
  # first bare word as the game.
  args = [
    "--no-tail"
    "{target}"
  ];
  path = [ pkgs.winetricks pkgs.cabextract pkgs.curl ];
  env = {
    # Proton's prefix, the shader cache, the log and the saves, all in {state}.
    LARP_HOME = "{state}/larp";
    # The DLSS the release ships; run.sh looks only under LARP_HOME otherwise.
    LARP_LINUX_DLSS_DIR = "${gotgPkgs.larp}/share/larp/bin/dlss";
    # Pinned: run.sh otherwise takes whichever Proton Steam has installed.
    PROTONPATH = "${gotgPkgs.proton-ge.steamcompattool}";
  };
  # Wine's builtin d3dcompiler_47.dll cannot compile SM 5.1 shaders, so host
  # ray tracing fails. Install the native Microsoft DLL on first launch.
  preLaunch = ''
    _pfx="$LARP_HOME/pfx"
    _dll="$_pfx/pfx/drive_c/windows/system32/d3dcompiler_47.dll"
    if [ ! -f "$_dll" ] || [ "$(stat -c '%s' "$_dll" 2>/dev/null || echo 0)" -lt 1000000 ]; then
      export PATH="$PROTONPATH/files/bin:$PATH"
      printf 'Installing native d3dcompiler_47.dll for host ray tracing...\n'
      WINEPREFIX="$_pfx/pfx" winetricks -q d3dcompiler_47
      if [ -f "$_dll" ] && [ "$(sha256sum "$_dll" | cut -d ' ' -f 1)" = "e994847e01a6f1e4cbdc5a864616ac262f67ee4f14db194984661a8d927ab7f4" ]; then
        printf 'Upgrading d3dcompiler_47.dll from the 2013 version to Windows SDK...\n'
        _tmp="$(mktemp -d)"
        curl -fsSL 'https://download.microsoft.com/download/38ab8f6d-3676-4860-ae84-3361308b9d7f/KIT_BUNDLE_WINDOWSSDK_MEDIACREATION/Installers/61d57a7a82309cd161a854a6f4619e52.cab' -o "$_tmp/compiler.cab"
        cabextract -q -L -F fil3585cb2ea5db13cc0838f8d06b5c9679 -d "$_tmp" "$_tmp/compiler.cab"
        printf '%s  %s\n' '3e56c1a0867aa04cbca948b3664fcac5d51275865cd044a45a3fd6ce636ee914' "$_tmp/fil3585cb2ea5db13cc0838f8d06b5c9679" | sha256sum -c -
        cp -n "$_dll" "$_dll.old-2013"
        cp "$_tmp/fil3585cb2ea5db13cc0838f8d06b5c9679" "$_dll"
        rm -rf "$_tmp"
      fi
    fi
  '';
  saves = [ "larp/data/**" ];
  # A dump that travelled as rar volumes; one that arrived as its tree is
  # placed by the client with no recipe.
  recipes.scene_archive = [
    helpers.steps.verifySfv
    helpers.steps.unrarTree
    helpers.steps.placeTree
  ];
}
