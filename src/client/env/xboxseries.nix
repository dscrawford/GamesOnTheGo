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
  path = [ pkgs.umu-launcher pkgs.cabextract pkgs.curl ];
  env = {
    # Proton's prefix, the shader cache, the log and the saves, all in {state}.
    LARP_HOME = "{state}/larp";
    # The DLSS the release ships; run.sh looks only under LARP_HOME otherwise.
    LARP_LINUX_DLSS_DIR = "${gotgPkgs.larp}/share/larp/bin/dlss";
    # Pinned: run.sh otherwise takes whichever Proton Steam has installed.
    # GOTG_PROTON picks another at launch (proton.sh).
    PROTONPATH = "${gotgPkgs.proton-ge.steamcompattool}";
    # winepulse has no ISpatialAudioClient rendering: the title sets it up, nothing
    # drains it, and GTA VI dies at +0x4dcbc9d. ALSA via PipeWire renders it.
    WINE_AUDIO_DRIVER = "alsa";
    WINEALSA_SPATIAL = "1";
  };
  # Wine's builtin d3dcompiler_47.dll cannot compile SM 5.1 shaders, so host
  # ray tracing fails. Download the native Microsoft DLL after the Proton
  # prefix is created; on a fresh prefix umu-run creates it first, otherwise
  # the DLL is placed into the existing system32.
  preLaunch = ''
    ${builtins.readFile ./proton.sh}
    gotg_proton_pick ge
    _pfx="$LARP_HOME/pfx"
    if [ ! -f "$_pfx/pfx/system.reg" ]; then
      printf 'Initializing Proton prefix...\n'
      WINEPREFIX="$_pfx" GAMEID=umu-default umu-run cmd /c exit 0 2>&1 || true
    fi
    _sys32="$_pfx/pfx/drive_c/windows/system32"
    _dll="$_sys32/d3dcompiler_47.dll"
    if [ ! -f "$_dll" ] || [ "$(stat -c '%s' "$_dll" 2>/dev/null || echo 0)" -lt 1000000 ]; then
      printf 'Installing native d3dcompiler_47.dll for host ray tracing...\n'
      _tmp="$(mktemp -d)"
      curl -fsSL 'https://download.microsoft.com/download/38ab8f6d-3676-4860-ae84-3361308b9d7f/KIT_BUNDLE_WINDOWSSDK_MEDIACREATION/Installers/61d57a7a82309cd161a854a6f4619e52.cab' -o "$_tmp/compiler.cab"
      cabextract -q -L -F fil3585cb2ea5db13cc0838f8d06b5c9679 -d "$_tmp" "$_tmp/compiler.cab"
      printf '%s  %s\n' '3e56c1a0867aa04cbca948b3664fcac5d51275865cd044a45a3fd6ce636ee914' "$_tmp/fil3585cb2ea5db13cc0838f8d06b5c9679" | sha256sum -c -
      mkdir -p "$_sys32"
      cp "$_tmp/fil3585cb2ea5db13cc0838f8d06b5c9679" "$_dll"
      rm -rf "$_tmp"
      _reg="$_pfx/pfx/user.reg"
      if [ -f "$_reg" ] && ! grep -q '"d3dcompiler_47"' "$_reg"; then
        if grep -q '^\[Software\\\\Wine\\\\DllOverrides\]' "$_reg"; then
          sed -i '/^\[Software\\\\Wine\\\\DllOverrides\]/a "d3dcompiler_47"="native"' "$_reg"
        else
          printf '\n[Software\\\\Wine\\\\DllOverrides]\n"d3dcompiler_47"="native"\n' >> "$_reg"
        fi
      fi
    fi
  '';
  # The saves by title id, and what rides with them; not the crash logs and
  # temp/ that used to make a bundle with no save in it look healthy.
  saves = [ "larp/data/*/saves/**" ];
  saveSettings = [
    "larp/data/settings.ini"
    "larp/data/larp/bindings.ini"
  ];
  # A dump that travelled as rar volumes; one that arrived as its tree is
  # placed by the client with no recipe.
  recipes.scene_archive = [
    helpers.steps.verifySfv
    helpers.steps.unrarTree
    helpers.steps.placeTree
  ];
}
