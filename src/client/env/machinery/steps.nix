# The processing steps a recipe pipeline is built from.
#
# A recipe is a list of these, run left to right by the harness lib.nix
# generates. Each step is { name, tools?, script }: the script runs with
#
#   $cur    the cursor — the artifact so far; starts as $raw (the staged
#           member directory) and each step reassigns it to what it produced
#   $raw    the staged member directory, untouched
#   $stage  scratch space, swept whole by the harness on any exit
#   $dest   the extensionless destination — a terminal step places
#           $dest.<ext>, because the artifact keeps the id and only the
#           recipe knows the format
#   fail    error-and-exit, prefixed with the step's name
#
# Tool paths are pinned by nix but each is overridable as GOTG_<name> — which
# is what lets a test stub a multi-gigabyte conversion into an echo.
{ pkgs }:

let
  inherit (pkgs) lib;

  # Updates and DLC ride beside the game as extras/<release>/ — a rar set, a
  # 7z, or loose containers. Each unpacks into one directory for place-bundle
  # to carry; the cursor stays on the game. No extras/ at all is fine.
  #
  # `keep` is the globs a loose or unpacked file must match to be an extra:
  # *.nsp and *.xci for Switch, *.o2r for a PaperBoat pack. A release holding
  # none of them is refused rather than installed empty.
  collectExtrasOf =
    keep:
    let
      pred = lib.concatMapStringsSep " -o " (g: "-iname '${g}'") keep;
    in
    {
      name = "collect-extras";
      tools.UNRAR = "${pkgs.unrar}/bin/unrar";
      tools.P7Z = "${pkgs._7zz}/bin/7zz";
      tools.RHASH = "${pkgs.rhash}/bin/rhash";
      script = ''
        out="$stage/extras"
        mkdir -p "$out"
        for release in "$raw"/extras/*/; do
          [ -d "$release" ] || continue
          name="$(basename "$release")"
          case "$name" in *[!A-Za-z0-9._-]* | "") fail "unusable extras release name: $name" ;; esac
          unpacked="$stage/extras-$name"
          mkdir -p "$unpacked"
          sfv="$(find "$release" -maxdepth 1 -name '*.sfv' | head -1 || true)"
          if [ -n "$sfv" ]; then
            (cd "$release" && "$RHASH" -c "$sfv") || fail "sfv verification failed in $name"
          fi
          rar="$(find "$release" -maxdepth 1 -name '*.rar' | head -1 || true)"
          sevenz="$(find "$release" -maxdepth 1 -name '*.7z' | head -1 || true)"
          # Both flatten (`e`), as the unrar step does, and both run under a
          # file-size cap: the catalog hash covers the archive, not what it
          # expands to, and the stage is on the games volume.
          if [ -n "$rar" ]; then
            (
              ulimit -f $((64 * 1024 * 1024))
              exec "$UNRAR" e -idq -o+ "$rar" "$unpacked/"
            ) || fail "unrar failed in $name"
          elif [ -n "$sevenz" ]; then
            (
              ulimit -f $((64 * 1024 * 1024))
              exec "$P7Z" e -bd -y -o"$unpacked" "$sevenz"
            ) >/dev/null || fail "extract failed in $name"
          else
            find "$release" -maxdepth 1 -type f \( ${pred} \) -exec mv -t "$unpacked" {} +
          fi
          [ -z "$(find "$unpacked" -type l -print -quit)" ] || fail "refusing a symlink in $name"
          found=0
          while IFS= read -r -d "" f; do
            # The name is the archive's to choose and lands in Ryujinx's json;
            # it is only a label there, so anything odd becomes an underscore.
            base="$(basename "$f")"
            base="''${base//[^A-Za-z0-9._-]/_}"
            mv "$f" "$out/$name-$base" || fail "could not collect $base"
            found=1
          done < <(find "$unpacked" -type f \( ${pred} \) -print0)
          [ "$found" = 1 ] || fail "no ${lib.concatMapStringsSep " or " (g: lib.removePrefix "*" g) keep} in $name"
        done
      '';
    };
in
{
  inherit collectExtrasOf;

  # Scene releases ship an .sfv; when one is present the volume set has to
  # match it before anything is unpacked. No .sfv is fine — not every source
  # has one — but a failing check is a refusal.
  verifySfv = {
    name = "verify-sfv";
    tools.RHASH = "${pkgs.rhash}/bin/rhash";
    script = ''
      sfv="$(find "$cur" -maxdepth 1 -name '*.sfv' | head -1 || true)"
      if [ -n "$sfv" ]; then
        (cd "$cur" && "$RHASH" -c "$sfv") || fail "sfv verification failed"
      fi
    '';
  };

  # A rar volume set: point unrar at the first volume and it reads the rest.
  # `e` rather than `x` — nothing downstream wants the archived directory
  # structure, and flattening removes the path-traversal surface entirely
  # instead of trusting the extractor's own checks. unrar is
  # unfree-redistributable; the flake already allows unfree for the emulators
  # themselves. libarchive is not a substitute — its RAR5 support is partial.
  unrar = {
    name = "unrar";
    tools.UNRAR = "${pkgs.unrar}/bin/unrar";
    script = ''
      rar="$(find "$cur" -maxdepth 1 -name '*.rar' | head -1 || true)"
      [ -n "$rar" ] || fail "no .rar in $cur"
      next="$stage/unrar"
      mkdir -p "$next"
      "$UNRAR" e -idq -o+ "$rar" "$next/" || fail "unrar failed"
      cur="$next"
    '';
  };

  # A rar set whose game is a tree, so `x`: the paths are the game. `-ol-`
  # leaves every link in the archive unmade, so nothing can be written through
  # one. One set, opened at its first volume -- unrar reads on by itself, and
  # started from a later volume it writes a truncated file over the whole one.
  unrarTree = {
    name = "unrar-tree";
    tools.UNRAR = "${pkgs.unrar}/bin/unrar";
    script = ''
      firsts=()
      unnumbered=()
      while IFS= read -r -d "" rar; do
        details="$("$UNRAR" l -c- -p- "$rar" </dev/null 2>/dev/null | sed -n 's/^Details: *//p' | head -n1 || true)"
        case "$details" in
          *volume*)
            volume="$(sed -n 's/.*volume \([0-9]\{1,9\}\).*/\1/p' <<<"$details")"
            # An older format's header says volume and no number; a name may.
            [ -n "$volume" ] ||
              volume="$(basename "$rar" | sed -n 's/.*\.part0*\([0-9]\{1,9\}\)\.rar$/\1/Ip' | head -n1)"
            ;;
          *) volume=1 ;;
        esac
        if [ -z "$volume" ]; then
          unnumbered+=("$rar")
        elif [ "$volume" -eq 1 ]; then
          firsts+=("$rar")
        fi
      done < <(find "$cur" -maxdepth 1 -type f -iname '*.rar' -print0 | sort -z -V)
      # Volumes nothing numbers: their order by name is all there is to go on.
      [ "''${#firsts[@]}" -gt 0 ] || firsts=("''${unnumbered[@]:0:1}")
      [ "''${#firsts[@]}" -eq 1 ] || fail "want one rar set in $cur, found ''${#firsts[@]} first volumes"
      next="$stage/unrar"
      mkdir -p "$next"
      # The catalog hash covers the volumes, not what they expand to.
      (
        ulimit -f $((64 * 1024 * 1024))
        exec "$UNRAR" x -idq -o+ -p- -ol- "''${firsts[0]}" "$next/" </dev/null
      ) || fail "unrar failed on $(basename "''${firsts[0]}")"
      # Packed from its own folder, the set holds that folder and the game is in it.
      while :; do
        mapfile -d "" -t top < <(find "$next" -mindepth 1 -maxdepth 1 -print0)
        [ "''${#top[@]}" -eq 1 ] && [ -d "''${top[0]}" ] && [ ! -L "''${top[0]}" ] || break
        next="''${top[0]}"
      done
      cur="$next"
    '';
  };

  # 7zz, the maintained official 7-Zip, not the long-unmaintained p7zip fork:
  # an archive parser is the largest attacker-controlled surface here.
  extract7z = {
    name = "7z";
    tools.P7Z = "${pkgs._7zz}/bin/7zz";
    script = ''
      archive="$(find "$cur" -maxdepth 1 \( -name '*.7z' -o -name '*.rar' -o -name '*.zip' \) | head -1 || true)"
      [ -n "$archive" ] || fail "no archive in $cur"
      next="$stage/extract"
      mkdir -p "$next"
      "$P7Z" x -bd -y -o"$next" "$archive" >/dev/null || fail "extract failed"
      cur="$next"
    '';
  };

  # An extraction leaves the game beside its filler — nfos, samples, subdirs.
  # The game is the big one. NUL-terminated throughout: extracted names are
  # the archive's to choose, and a newline in one would otherwise forge a
  # second "larger file" line pointing anywhere at all.
  pickLargest = {
    name = "pick-largest";
    script = ''
      pick="$(find "$cur" -type f -printf '%s\t%p\0' | sort -z -rn | head -z -n1 | cut -z -f2- | tr -d '\0' || true)"
      [ -n "$pick" ] || fail "nothing to pick in $cur"
      case "$(realpath -- "$pick")" in
        "$(realpath -- "$cur")"/*) ;;
        *) fail "picked path escapes $cur" ;;
      esac
      cur="$pick"
    '';
  };

  # A zipped ROM, for the ports that read a bare file rather than the archive
  # it is distributed in.
  unzip = {
    name = "unzip";
    tools.UNZIP = "${pkgs.unzip}/bin/unzip";
    script = ''
      zip="$(find "$cur" -maxdepth 1 -name '*.zip' | head -1 || true)"
      [ -n "$zip" ] || fail "no .zip in $cur"
      next="$stage/unzip"
      mkdir -p "$next"
      # The catalog hash covers the zip, not its expansion; a ROM here is tens
      # of megabytes, so a member unpacking past 1GiB is an attack on the disk.
      (
        ulimit -f $((1024 * 1024))
        exec "$UNZIP" -q "$zip" -d "$next"
      ) || fail "unzip failed"
      cur="$next"
    '';
  };

  # A fake PKG unpacked into the tree shadPS4 runs. pkg_makegp4, because
  # pkg_extract leaves param.sfo behind; fake packages share the zero passcode.
  unpackPs4Pkg = {
    name = "unpack-pkg";
    tools.PKGTOOL = "${pkgs.liborbispkg-pkgtool}/bin/pkgtool";
    script = ''
      [ -f "$cur" ] || fail "unpack-pkg needs a file, got $(basename "$cur")"
      next="$stage/pkg"
      # The catalog hash covers the package; nothing in it unpacks past 256 GiB.
      # .NET's W^X double mapping sizes a memfd past any file cap, so it is off.
      (
        ulimit -f $((256 * 1024 * 1024))
        DOTNET_EnableWriteXorExecute=0 exec "$PKGTOOL" pkg_makegp4 --passcode 00000000000000000000000000000000 "$cur" "$next"
      ) >/dev/null || fail "pkgtool could not unpack $(basename "$cur")"
      rm -f "$next"/*.gp4
      [ -f "$next/eboot.bin" ] || fail "$(basename "$cur") holds no eboot.bin"
      cur="$next"
    '';
  };

  # Terminal: the whole tree, placed as the extensionless destination — the
  # shape overrides.json calls unzip, where the launch target is resolved by
  # glob inside it. An archive's contents are its own to choose and extractors
  # recreate symlink entries, so a tree carrying one is refused at the sink:
  # what lands in the games directory is plain files only.
  placeTree = {
    name = "place-tree";
    script = ''
      [ -z "$(find "$cur" -type l -print -quit)" ] || fail "refusing a tree containing symlinks"
      rm -rf "$dest"
      mv "$cur" "$dest" || fail "could not place $dest"
      cur="$dest"
    '';
  };

  # Terminal: a disc as its cue sheet and tracks, placed as <id>/ with the
  # sheet renamed <id>.cue for resolve_target. The tracks keep their names,
  # because the sheet refers to them by name.
  placeCueTree = {
    name = "place-cue-tree";
    script = ''
      [ -z "$(find "$cur" -type l -print -quit)" ] || fail "refusing a tree containing symlinks"
      cues=()
      while IFS= read -r -d "" cue; do cues+=("$cue"); done \
        < <(find "$cur" -maxdepth 1 -type f -iname '*.cue' -print0)
      [ "''${#cues[@]}" -eq 1 ] || fail "want one .cue in the disc, found ''${#cues[@]}"
      sheet="$(basename "''${cues[0]}")"
      rm -rf "$dest"
      mv "$cur" "$dest" || fail "could not place $dest"
      [ "$sheet" = "$(basename "$dest").cue" ] ||
        mv "$dest/$sheet" "$dest/$(basename "$dest").cue" || fail "could not rename $sheet"
      cur="$dest"
    '';
  };

  # Terminal: the source names the format. Emulators dispatch on the
  # extension, so it has to survive the rename onto the id — but it is an
  # extracted name's to choose, so anything but a plain one is refused rather
  # than installed as it stands.
  keepExtension = {
    name = "keep-extension";
    script = ''
      [ -f "$cur" ] || fail "keep-extension needs a file, got $(basename "$cur")"
      ext="$(basename "$cur")"
      ext="''${ext##*.}"
      case "$ext" in
        *[!A-Za-z0-9]* | "") fail "unusable extension on $(basename "$cur")" ;;
      esac
      mv "$cur" "$dest.''${ext,,}" || fail "could not place $dest.''${ext,,}"
      cur="$dest.''${ext,,}"
    '';
  };

  # The largest file directly in the cursor — a loose container that arrived
  # as itself, with nothing to unpack. pick-largest would look into extras/.
  pickBase = {
    name = "pick-base";
    script = ''
      pick="$(find "$cur" -maxdepth 1 -type f -printf '%s\t%p\0' | sort -z -rn | head -z -n1 | cut -z -f2- | tr -d '\0' || true)"
      [ -n "$pick" ] || fail "nothing to pick in $cur"
      cur="$pick"
    '';
  };

  # Switch's: updates and DLC are containers Ryujinx reads.
  collectExtras = collectExtrasOf [
    "*.nsp"
    "*.xci"
  ];

  # Terminal: the game as <id>/<id>.<ext> with its extras/ beside it — a
  # directory install, so the emulator's update and DLC registration has one
  # place to read.
  placeBundle = {
    name = "place-bundle";
    script = ''
      [ -f "$cur" ] && [ ! -L "$cur" ] || fail "place-bundle needs a file, got $(basename "$cur")"
      ext="$(basename "$cur")"
      ext="''${ext##*.}"
      case "$ext" in
        *[!A-Za-z0-9]* | "") fail "unusable extension on $(basename "$cur")" ;;
      esac
      rm -rf "$dest"
      mkdir -p "$dest/extras"
      mv "$cur" "$dest/$(basename "$dest").''${ext,,}" || fail "could not place $(basename "$dest").''${ext,,}"
      if [ -d "$stage/extras" ]; then
        find "$stage/extras" -mindepth 1 -maxdepth 1 -exec mv -t "$dest/extras" {} +
      fi
      cur="$dest"
    '';
  };

  # Terminal: what collect-extras unpacked, put beside a bundle that is already
  # installed. The top-up: a game installed with 1.4.3, and 1.4.2 -- the one
  # version its mods run on -- attached to the catalog afterwards. Only
  # extras/ is touched; the game and the releases already there stay as they
  # are, and a name that is already taken is left rather than replaced.
  mergeExtras = {
    name = "merge-extras";
    script = ''
      [ -d "$dest" ] || fail "merge-extras needs an installed bundle at $dest"
      mkdir -p "$dest/extras"
      if [ -d "$stage/extras" ]; then
        find "$stage/extras" -mindepth 1 -maxdepth 1 -exec mv -n -t "$dest/extras" {} +
      fi
      cur="$dest"
    '';
  };

  # Terminal: whatever disc image came out of the archive, stored as the RVZ
  # the emulator wants.
  convertRvz = {
    name = "convert-rvz";
    tools.DOLPHIN_TOOL = "${pkgs.dolphin-emu}/bin/dolphin-tool";
    script = ''
      "$DOLPHIN_TOOL" convert -f rvz -b 131072 -c zstd -l 5 -i "$cur" -o "$dest.rvz" ||
        fail "conversion failed"
      cur="$dest.rvz"
    '';
  };

  # Terminal: a PS2 disc as CHD. A CD title's cue wins over its bigger tracks,
  # since only the cue says how they fit; a DVD title is its one .iso.
  convertChd = {
    name = "convert-chd";
    tools.CHDMAN = "${pkgs.mame-tools}/bin/chdman";
    script = ''
      disc="$(find "$cur" -type f -iname '*.cue' -print -quit || true)"
      mode=createcd
      if [ -z "$disc" ]; then
        disc="$(find "$cur" -type f -printf '%s\t%p\0' | sort -z -rn | head -z -n1 | cut -z -f2- | tr -d '\0' || true)"
        mode=createdvd
      fi
      [ -n "$disc" ] || fail "no disc image in $cur"
      "$CHDMAN" "$mode" -i "$disc" -o "$dest.chd" >/dev/null || fail "conversion failed"
      cur="$dest.chd"
    '';
  };
}
