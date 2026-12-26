# CrashWOC: NuWorld, the native Crash Bandicoot: The Wrath of Cortex port off
# its decomp. Upstream's Linux tarball patched onto nixpkgs; SDL3 is linked in
# and dlopens the rest. NuWorldUpdater is left out: it replaces the install.
{
  lib,
  stdenv,
  fetchurl,
  fetchFromGitHub,
  python3,
  autoPatchelfHook,
  libglvnd,
  libxkbcommon,
  wayland,
  libx11,
  libxext,
  libxrandr,
  libxcursor,
  libxi,
  libxfixes,
  libxscrnsaver,
  libxtst,
  libdrm,
  vulkan-loader,
  alsa-lib,
  libpulseaudio,
  pipewire,
  udev,
  dbus,
}:
stdenv.mkDerivation (finalAttrs: {
  pname = "crashwoc";
  version = "0.12.0";

  src = fetchurl {
    url =
      "https://github.com/denzi-gh/crashwoc-nuworld/releases/download/"
      + "v${finalAttrs.version}/CrashWOC-NuWorld-v${finalAttrs.version}-linux-x86_64.tar.gz";
    hash = "sha256-Ein/ilaR/dfwpGRAaD1RM5vo/R0Z0R2r//UbmyOUOqs=";
  };

  # The level pictures NuWorld downloads from its repo, on every launch, for
  # any that is missing; the env links these in so it never does.
  previews = fetchFromGitHub {
    owner = "denzi-gh";
    repo = "crashwoc-nuworld";
    tag = "v${finalAttrs.version}";
    postFetch = "mv $out/assets/previews previews && rm -rf $out && mv previews $out";
    hash = "sha256-Ma3e/NJE85jcUJN0n6OLtCD8BSeGSizd2/b8prgtutM=";
  };

  nativeBuildInputs = [
    autoPatchelfHook
    (python3.withPackages (ps: [ ps.pyelftools ]))
  ];

  # What its SDL3 dlopens, from the ELF's dlopen notes. libcurl is left off on
  # purpose: without it the update check and the preview download get nowhere
  # (and the env links in every preview, so the download never needs to run).
  buildInputs = [
    stdenv.cc.cc.lib
    libglvnd
    libxkbcommon
    wayland
    libx11
    libxext
    libxrandr
    libxcursor
    libxi
    libxfixes
    libxscrnsaver
    libxtst
    libdrm
    vulkan-loader
    alsa-lib
    libpulseaudio
    pipewire
    udev
    dbus
  ];
  # GLES 1 and the Steam API are optional to SDL and the port alike.
  autoPatchelfIgnoreMissingDeps = [
    "libGLES_CM.so.1"
    "libGLESv1_CM.so.1"
    "libsteam_api.so"
  ];

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall
    install -Dm755 NuWorld $out/bin/NuWorld
    install -Dm644 -t $out/share/doc/crashwoc README.txt THIRD_PARTY_NOTICES.txt
    install -Dm644 nuworld.png $out/share/icons/hicolor/256x256/apps/nuworld.png
    # Exactly the files, sizes and sha256s this binary would download.
    python3 -I ${./preview-table.py} NuWorld >table
    [ -s table ]
    while read -r name size sha; do
      file=$previews/$name
      [ "$(stat -c %s "$file")" = "$size" ] && [ "$(sha256sum <"$file" | cut -d' ' -f1)" = "$sha" ] \
        || { echo "$name is not the picture NuWorld expects" >&2; exit 1; }
      install -Dm644 "$file" "$out/share/crashwoc/previews/$name"
    done <table
    runHook postInstall
  '';

  meta = {
    description = "Native PC port of Crash Bandicoot: The Wrath of Cortex (PS2)";
    homepage = "https://github.com/denzi-gh/crashwoc-nuworld";
    # The pictures are from the same GPL-3.0 repository.
    license = lib.licenses.gpl3Only;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = [ "x86_64-linux" ];
    mainProgram = "NuWorld";
  };
})
