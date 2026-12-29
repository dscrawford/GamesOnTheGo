# The recipe chains, with the heavy tools stubbed: what is asserted is the
# plumbing — sfv gate, staging, largest-file selection, conversion arguments,
# cleanup — not a real unrar or a real disc conversion.
{ pkgs, packages }:
let
  switch = packages.env-switch;
  gamecube = packages.env-gamecube;
  threeds = packages.env-3ds;
  ps2 = packages.env-ps2;
  psx = packages.env-psx;
  # The real harkinian envs are too heavy to build in a check (they
  # carry the ports); a dummy port pins the helper's contract at
  # eval time instead. Both handlers, because the same zip is
  # single_file from the games-root pass and no_intro_set from the
  # DAT torrent path.
  harkinianProbe =
    (import ../../src/client/env/machinery/helpers.nix {
      inherit pkgs;
      inherit (pkgs) lib;
    }).harkinianPort
      {
        port = harkinianPort;
        bin = "probe-port";
        appName = "probe";
        archives = [ "probe.o2r" ];
        config = "probe.json";
      };
  # Stands in for the port's first run: it says it ran and leaves an archive,
  # as extraction does. Its version is what the archive is stamped with.
  harkinianPort =
    pkgs.writeShellScriptBin "probe-port" ''
      touch ran
      touch probe.o2r
    ''
    // {
      version = "2.0";
    };
  # The one game environment that composes the unzip recipe itself rather
  # than inheriting it from a helper. Imported with a stand-in for the port
  # so this stays an eval — building the real one would pull the whole
  # recompilation into a check about plumbing.
  dk64Probe = import ../../src/client/env/games/n64/usa.donkey_kong_64.nix {
    inherit pkgs;
    inherit (pkgs) lib;
    helpers = import ../../src/client/env/machinery/helpers.nix {
      inherit pkgs;
      inherit (pkgs) lib;
    };
    gotgPkgs = {
      dk64recomp = pkgs.coreutils;
      snowboardkids2recomp = pkgs.coreutils;
      snowboardkidsrecomp = pkgs.coreutils;
      mariopartytrinityrecomp = pkgs.coreutils;
      snap64recomp = pkgs.coreutils;
      hm64recomp = pkgs.coreutils;
      waverace64recomp = pkgs.coreutils;
    };
  };
  # A game that, the first time, does what the overlay does when somebody
  # picks a save -- names it in the session and stops -- and the second time
  # ends on its own with a status worth passing on. PROBE_MODE=sleep is a
  # game that runs until it is stopped.
  restartEmulator = pkgs.writeShellScriptBin "probe-game" ''
    echo run >> "$PROBE_LOG"
    if [ "''${PROBE_MODE:-}" = sleep ]; then exec sleep 30; fi
    if [ ! -e "$PROBE_LOG.restarted" ] && [ -n "''${GOTG_SESSION_DIR:-}" ]; then
      touch "$PROBE_LOG.restarted"
      printf 'remote:3' > "$GOTG_SESSION_DIR/restart"
      exit 0
    fi
    exit 7
  '';
  restartProbe =
    (import ../../src/client/env/machinery/lib.nix {
      inherit pkgs;
      inherit (pkgs) lib;
    })
      {
        name = "env-n64-usa_probe";
        emulator = restartEmulator;
        bin = "probe-game";
        saves = [ "saves/**" ];
      };
  # A port that seeds its controls, asked by the overlay for GOTG's back: the
  # first run names `defaults`, the second ends; preLaunch logs what it saw.
  defaultsEmulator = pkgs.writeShellScriptBin "probe-game" ''
    echo "run ''${GOTG_CONTROL_DEFAULTS:-}" >> "$PROBE_LOG"
    if [ ! -e "$PROBE_LOG.restarted" ]; then
      touch "$PROBE_LOG.restarted"
      printf defaults > "$GOTG_SESSION_DIR/restart"
      exit 0
    fi
    exit 7
  '';
  defaultsProbe =
    (import ../../src/client/env/machinery/lib.nix {
      inherit pkgs;
      inherit (pkgs) lib;
    })
      {
        name = "env-n64-usa_probe_port";
        emulator = defaultsEmulator;
        bin = "probe-game";
        saves = [ "saves/**" ];
        controlDefaults = true;
        preLaunch = ''echo "pre ''${GOTG_CONTROL_DEFAULTS:-}" >> "$PROBE_LOG"'';
      };
  # Animal Crossing's own recipe (disc plus HD pack), on an env with no port in it.
  acProbe =
    (import ../../src/client/env/machinery/lib.nix {
      inherit pkgs;
      inherit (pkgs) lib;
    })
      {
        name = "recipe-ac";
        emulator = pkgs.coreutils;
        bin = "true";
        inherit
          (import ../../src/client/env/games/gamecube/usa.animal_crossing.nix {
            inherit pkgs;
            helpers = import ../../src/client/env/machinery/helpers.nix {
              inherit pkgs;
              inherit (pkgs) lib;
            };
            gotgPkgs.nookery = pkgs.coreutils;
          })
          recipes
          ;
      };
  overrides = builtins.fromJSON (builtins.readFile ../../src/client/data/overrides.json);

  # An environment nothing ships, composing its own pipeline from the
  # step library — the check that steps are usable à la carte, not
  # only through the two canned recipes.
  probe =
    (import ../../src/client/env/machinery/lib.nix {
      inherit pkgs;
      inherit (pkgs) lib;
    })
      {
        name = "recipe-probe";
        emulator = pkgs.coreutils;
        bin = "true";
        # One glob of each shape: a directory tree, and a file
        # pattern whose wildcard segment must not become a mkdir.
        saves = [
          "saves/**"
          "data/probe/probe*.json"
        ];
        recipes =
          let
            steps = import ../../src/client/env/machinery/steps.nix { inherit pkgs; };
          in
          {
            probe_archive = [
              steps.extract7z
              steps.pickLargest
              steps.keepExtension
            ];
            # A second handler in the same env: the dispatch case
            # grows a branch and the tool exports merge across
            # pipelines.
            probe_scene = [
              steps.unrar
              steps.pickLargest
              steps.keepExtension
            ];
            # The harkinian shape, unstubbed: unzip is small enough
            # to run for real.
            probe_zip = [
              steps.unzip
              steps.placeTree
            ];
            # A game that is a tree, in rar volumes: the real unrar, since
            # which volume it is started from is the whole of the step.
            probe_rar_tree = [
              steps.unrarTree
              steps.placeTree
            ];
            # A composition mistake: unzip leaves a directory
            # cursor, which keep-extension must refuse rather than
            # install <id>.unzip that nothing resolves as installed.
            probe_dir_ext = [
              steps.unzip
              steps.keepExtension
            ];
            # Inline on purpose — this pins the harness, not a
            # step. A tool must be bound, never exported: Info-ZIP's
            # unzip reads an UNZIP environment variable as prepended
            # arguments, so an exported binding hands unzip its own
            # binary as the archive.
            probe_hygiene = [
              {
                name = "assert-unexported";
                tools.UNZIP = "${pkgs.unzip}/bin/unzip";
                script = ''
                  [ -x "$UNZIP" ] || fail "UNZIP is not bound inside the script"
                  if env | grep -q '^UNZIP='; then
                    fail "UNZIP is exported — unzip would read it as prepended arguments"
                  fi
                  mkdir -p "$dest"
                '';
              }
            ];
          };
      };
in
assert pkgs.lib.assertMsg (
  harkinianProbe.recipes ? single_file && harkinianProbe.recipes ? no_intro_set
) "harkinianPort must carry its unzip recipe for both single_file and no_intro_set";
assert pkgs.lib.assertMsg (
  dk64Probe.recipes ? single_file && dk64Probe.recipes ? no_intro_set
) "the DK64 environment must carry its unzip recipe for both single_file and no_intro_set";
assert pkgs.lib.assertMsg (
  map (s: s.name) dk64Probe.recipes.single_file == [
    "unzip"
    "place-tree"
  ]
) "the DK64 environment must unpack through the step library, not by hand in preLaunch";
# The two halves of `unzip` live in different files and are silently useless
# apart: the recipe unpacks, and this flag is how the CLI knows the shape of
# the path before anything is built. A recipe without the flag installs a tree
# the CLI then looks for under the archive's name.
assert pkgs.lib.assertMsg (
  (overrides."n64/usa.donkey_kong_64" or { }).unzip or false
) "src/client/data/overrides.json must mark n64/usa.donkey_kong_64 unzip, to match its recipe";
pkgs.runCommand "check-recipes" {
  # jq: the Harkinian probe's preLaunch edits the port's settings file (menuFromPad).
  nativeBuildInputs = [
    pkgs.zip
    pkgs.jq
    pkgs.rar
  ];
} ''
  export HOME=$TMPDIR
  mkdir -p $TMPDIR/bin

  cat > $TMPDIR/bin/unrar <<'EOF'
  #!${pkgs.runtimeShell}
  # unrar e -idq -o+ <rar> <stage/>: drop two "extracted" files, sizes apart.
  eval "stage=\''${$#}"
  name=game.xci
  [ "''${GOTG_TEST_UPPER:-0}" = 1 ] && name=GAME.XCI
  printf 'big' > "$stage/$name"
  printf 'x' > "$stage/readme.txt"
  EOF
  cat > $TMPDIR/bin/rhash <<'EOF'
  #!${pkgs.runtimeShell}
  [ "''${GOTG_TEST_SFV_FAILS:-0}" = 1 ] && exit 1
  exit 0
  EOF
  cat > $TMPDIR/bin/7z <<'EOF'
  #!${pkgs.runtimeShell}
  for arg in "$@"; do case "$arg" in -o*) stage="''${arg#-o}";; esac; done
  if [ "''${GOTG_TEST_7Z_EMPTY:-0}" = 1 ]; then exit 0; fi
  if [ "''${GOTG_TEST_7Z_CUE:-0}" = 1 ]; then
    printf 'track-bytes-longer-than-the-cue' > "$stage/game (Track 1).bin"
    printf 'cue' > "$stage/game.cue"
    exit 0
  fi
  if [ "''${GOTG_TEST_7Z_MANY:-0}" = 1 ]; then
    for i in $(seq 3000); do
      printf 'x' > "$stage/padding-file-with-a-long-name-to-fill-the-pipe-buffer-$i.bin"
    done
  fi
  printf 'iso-bytes' > "$stage/game.iso"
  EOF
  cat > $TMPDIR/bin/dolphin-tool <<'EOF'
  #!${pkgs.runtimeShell}
  prev=""; in=""; out=""
  for arg in "$@"; do
    case "$prev" in -i) in="$arg";; -o) out="$arg";; esac
    prev="$arg"
  done
  [ -f "$in" ] || exit 1
  printf 'rvz-of:%s' "$(cat "$in")" > "$out"
  EOF
  cat > $TMPDIR/bin/chdman <<'EOF'
  #!${pkgs.runtimeShell}
  mode="$1"; prev=""; in=""; out=""
  for arg in "$@"; do
    case "$prev" in -i) in="$arg";; -o) out="$arg";; esac
    prev="$arg"
  done
  [ -f "$in" ] || exit 1
  printf '%s-of:%s' "$mode" "$(cat "$in")" > "$out"
  EOF
  chmod +x $TMPDIR/bin/*

  export GOTG_UNRAR=$TMPDIR/bin/unrar GOTG_RHASH=$TMPDIR/bin/rhash
  export GOTG_P7Z=$TMPDIR/bin/7z GOTG_DOLPHIN_TOOL=$TMPDIR/bin/dolphin-tool
  export GOTG_CHDMAN=$TMPDIR/bin/chdman

  # Scene: sfv verified, largest file wins, staging swept.
  raw=$TMPDIR/raw-scene && mkdir -p $raw
  touch $raw/group.rar $raw/group.r00 $raw/group.sfv
  ${switch}/bin/gotg-recipe scene_archive $raw $TMPDIR/out/world.game
  [ "$(cat $TMPDIR/out/world.game/world.game.xci)" = big ]
  [ -z "$(ls -A $TMPDIR/out | grep gotg-recipe || true)" ]

  # Scene with a failing sfv: refused, nothing installed.
  if GOTG_TEST_SFV_FAILS=1 ${switch}/bin/gotg-recipe scene_archive $raw $TMPDIR/out2/x; then
    echo "a failing sfv must fail the recipe" >&2; exit 1
  fi
  [ ! -e $TMPDIR/out2/x ]

  # Disc: extract then convert, chained through the stubs.
  raw=$TMPDIR/raw-disc && mkdir -p $raw
  touch "$raw/Game (USA).7z"
  ${gamecube}/bin/gotg-recipe single_archive $raw $TMPDIR/out/usa.game
  [ "$(cat $TMPDIR/out/usa.game.rvz)" = "rvz-of:iso-bytes" ]

  # Animal Crossing: the RVZ in a bundle, the HD pack's zip kept whole beside
  # it, and never picked as the disc for being the bigger file.
  acraw=$TMPDIR/raw-ac && mkdir -p "$acraw/extras/mod_v25"
  touch "$acraw/Animal Crossing (USA).7z"
  head -c 4096 /dev/zero > "$acraw/extras/mod_v25/ACHD V25.zip"
  ${acProbe}/bin/gotg-recipe single_archive $acraw $TMPDIR/out/usa.ac
  [ "$(cat $TMPDIR/out/usa.ac/usa.ac.rvz)" = "rvz-of:iso-bytes" ]
  [ "$(stat -c %s $TMPDIR/out/usa.ac/extras/mod_v25-ACHD_V25.zip)" = 4096 ]
  [ ! -e $TMPDIR/out/usa.ac.rvz ]
  # A newer release, topped up onto that bundle.
  acraw=$TMPDIR/raw-ac-topup && mkdir -p "$acraw/extras/mod_v26"
  printf 'v26' > "$acraw/extras/mod_v26/ACHD V26.zip"
  ${acProbe}/bin/gotg-recipe extras $acraw $TMPDIR/out/usa.ac
  [ "$(cat $TMPDIR/out/usa.ac/extras/mod_v26-ACHD_V26.zip)" = v26 ]
  [ "$(cat $TMPDIR/out/usa.ac/usa.ac.rvz)" = "rvz-of:iso-bytes" ]

  # A PS2 DVD is its .iso; a PS2 CD is its cue, never the bigger track beside it.
  ${ps2}/bin/gotg-recipe single_archive $raw $TMPDIR/out/usa.ps2dvd
  [ "$(cat $TMPDIR/out/usa.ps2dvd.chd)" = "createdvd-of:iso-bytes" ]
  GOTG_TEST_7Z_CUE=1 ${ps2}/bin/gotg-recipe single_archive $raw $TMPDIR/out/usa.ps2cd
  [ "$(cat $TMPDIR/out/usa.ps2cd.chd)" = "createcd-of:cue" ]

  # A PlayStation disc: the sheet becomes <id>.cue, its tracks keep their
  # names beside it.
  GOTG_TEST_7Z_CUE=1 ${psx}/bin/gotg-recipe single_archive $raw $TMPDIR/out/usa.disc
  [ "$(cat $TMPDIR/out/usa.disc/usa.disc.cue)" = cue ]
  [ -e "$TMPDIR/out/usa.disc/game (Track 1).bin" ]
  [ ! -e $TMPDIR/out/usa.disc/game.cue ]
  grep -q '"single_archive"' ${psx}/share/gotg/recipe.json

  # An unknown handler is a refusal, not a guess.
  if ${switch}/bin/gotg-recipe mystery $raw $TMPDIR/out/y 2>$TMPDIR/err-dispatch; then
    echo "an unknown handler must fail" >&2; exit 1
  fi
  grep -q 'gotg-recipe\[dispatch\]' $TMPDIR/err-dispatch

  # A pipeline composed à la carte: extract, pick, keep the extension
  # — no conversion — through an env the tree does not ship.
  raw=$TMPDIR/raw-probe && mkdir -p $raw
  touch "$raw/Game (USA).7z"
  ${probe}/bin/gotg-recipe probe_archive $raw $TMPDIR/out/usa.probe
  [ "$(cat $TMPDIR/out/usa.probe.iso)" = iso-bytes ]

  # A step that fails names itself, and staging is swept even then.
  raw=$TMPDIR/raw-empty && mkdir -p $raw
  if ${probe}/bin/gotg-recipe probe_archive $raw $TMPDIR/out3/x 2>$TMPDIR/err; then
    echo "an empty raw dir must fail the extract step" >&2; exit 1
  fi
  grep -q 'gotg-recipe\[7z\]' $TMPDIR/err
  [ -z "$(ls -A $TMPDIR/out3 | grep gotg-recipe || true)" ]

  # Scene without an .sfv: absence is fine, only a failing check
  # refuses — and an uppercase extension is stored lowercase, or the
  # emulator cannot dispatch on it.
  raw=$TMPDIR/raw-nosfv && mkdir -p $raw
  touch $raw/group.rar $raw/group.r00
  GOTG_TEST_UPPER=1 ${switch}/bin/gotg-recipe scene_archive $raw $TMPDIR/out/nosfv.game
  [ "$(cat $TMPDIR/out/nosfv.game/nosfv.game.xci)" = big ]

  # An extraction that succeeds but yields nothing fails
  # mid-pipeline: the picking step names itself, and the
  # already-populated staging is swept.
  raw=$TMPDIR/raw-hollow && mkdir -p $raw
  touch "$raw/Hollow.7z"
  if GOTG_TEST_7Z_EMPTY=1 ${probe}/bin/gotg-recipe probe_archive $raw $TMPDIR/out4/x 2>$TMPDIR/err2; then
    echo "an empty extraction must fail the pick step" >&2; exit 1
  fi
  grep -q 'gotg-recipe\[pick-largest\]' $TMPDIR/err2
  [ -z "$(ls -A $TMPDIR/out4 | grep gotg-recipe || true)" ]

  # An extraction with many files must still pick the largest: head
  # closing the pipe early must not kill the pipeline under pipefail.
  raw=$TMPDIR/raw-many && mkdir -p $raw
  touch "$raw/Many.7z"
  GOTG_TEST_7Z_MANY=1 ${probe}/bin/gotg-recipe probe_archive $raw $TMPDIR/out/many.probe
  [ "$(cat $TMPDIR/out/many.probe.iso)" = iso-bytes ]

  # A destination with spaces survives the quoting end to end —
  # staging is derived from its dirname.
  raw=$TMPDIR/raw-spaced && mkdir -p $raw
  touch "$raw/Game (USA).7z"
  ${probe}/bin/gotg-recipe probe_archive $raw "$TMPDIR/out dir/usa.probe"
  [ "$(cat "$TMPDIR/out dir/usa.probe.iso")" = iso-bytes ]

  # The second handler of a multi-handler env dispatches
  # independently.
  raw=$TMPDIR/raw-two && mkdir -p $raw
  touch $raw/group.rar
  ${probe}/bin/gotg-recipe probe_scene $raw $TMPDIR/out/two.game
  [ "$(cat $TMPDIR/out/two.game.xci)" = big ]

  # A zipped ROM becomes the unpacked tree at the bare destination —
  # the harkinian shape, with the real unzip.
  raw=$TMPDIR/raw-zip && mkdir -p $raw
  printf 'rom bytes' > "$TMPDIR/Zelda (USA).z64"
  (cd $TMPDIR && zip -q "$raw/usa.zelda.zip" "Zelda (USA).z64")
  ${probe}/bin/gotg-recipe probe_zip $raw $TMPDIR/out/usa.zelda
  [ "$(cat "$TMPDIR/out/usa.zelda/Zelda (USA).z64")" = "rom bytes" ]

  # A tree carrying a symlink is refused at the sink, whole.
  raw=$TMPDIR/raw-link && mkdir -p $raw/dir
  printf 'rom bytes' > "$raw/dir/game.z64"
  ln -s /etc/passwd "$raw/dir/escape"
  (cd $raw/dir && zip -qy "$raw/usa.linked.zip" game.z64 escape)
  rm -rf $raw/dir
  if ${probe}/bin/gotg-recipe probe_zip $raw $TMPDIR/out-link/x 2>$TMPDIR/err-link; then
    echo "a zip planting a symlink must be refused" >&2; exit 1
  fi
  grep -q 'symlink' $TMPDIR/err-link
  [ ! -e $TMPDIR/out-link/x ]

  # A tree cut into volumes named 1.rar, 2.rar: unpacked once, from the first,
  # with the folder it was packed from taken off. Started from a later volume
  # unrar leaves a short file where the whole one was.
  mkdir -p $TMPDIR/dump/tree/data $TMPDIR/raw-rar-tree
  head -c 300000 /dev/urandom > $TMPDIR/dump/tree/game_scarlett_master.exe
  head -c 200000 /dev/urandom > $TMPDIR/dump/tree/data/common.rpf
  (cd $TMPDIR/dump && rar a -idq -v150k -r $TMPDIR/set.rar tree)
  n=1
  for part in $(ls $TMPDIR/set.part*.rar | sort -V); do
    mv "$part" $TMPDIR/raw-rar-tree/$n.rar
    n=$((n + 1))
  done
  [ "$n" -gt 3 ] || { echo "the probe set must span volumes, got $((n - 1))" >&2; exit 1; }
  GOTG_UNRAR=${pkgs.unrar}/bin/unrar ${probe}/bin/gotg-recipe probe_rar_tree $TMPDIR/raw-rar-tree $TMPDIR/out/usa.tree
  cmp $TMPDIR/dump/tree/game_scarlett_master.exe $TMPDIR/out/usa.tree/game_scarlett_master.exe
  cmp $TMPDIR/dump/tree/data/common.rpf $TMPDIR/out/usa.tree/data/common.rpf
  [ ! -e $TMPDIR/out/usa.tree/tree ]

  # Two sets in one directory are two games: refused, not merged.
  raw=$TMPDIR/raw-two-sets && mkdir -p $raw
  cp $TMPDIR/raw-rar-tree/1.rar $raw/a.part1.rar
  cp $TMPDIR/raw-rar-tree/1.rar $raw/b.part1.rar
  if GOTG_UNRAR=${pkgs.unrar}/bin/unrar ${probe}/bin/gotg-recipe probe_rar_tree $raw $TMPDIR/out8/x 2>$TMPDIR/err-sets; then
    echo "two first volumes must be refused" >&2; exit 1
  fi
  grep -q 'found 2 first volumes' $TMPDIR/err-sets

  # A set with its first volume missing is not started from the second.
  raw=$TMPDIR/raw-headless && mkdir -p $raw
  cp $TMPDIR/raw-rar-tree/2.rar $TMPDIR/raw-rar-tree/3.rar $raw/
  if GOTG_UNRAR=${pkgs.unrar}/bin/unrar ${probe}/bin/gotg-recipe probe_rar_tree $raw $TMPDIR/out9/x 2>$TMPDIR/err-headless; then
    echo "a set without its first volume must be refused" >&2; exit 1
  fi
  grep -q 'found 0 first volumes' $TMPDIR/err-headless

  # A set carrying links -- one out of the tree, one to an absolute path -- and
  # a file addressed through the first: no link is made, nothing lands outside.
  mkdir -p $TMPDIR/hostile/tree $TMPDIR/raw-hostile
  printf 'game' > $TMPDIR/hostile/tree/game_scarlett_master.exe
  ln -s ../../../../escaped $TMPDIR/hostile/tree/d
  ln -s /etc/passwd $TMPDIR/hostile/tree/abs
  (cd $TMPDIR/hostile && rar a -idq -ol -r $TMPDIR/raw-hostile/set.rar tree)
  rm $TMPDIR/hostile/tree/d $TMPDIR/hostile/tree/abs
  mkdir $TMPDIR/hostile/tree/d && printf 'through' > $TMPDIR/hostile/tree/d/file
  (cd $TMPDIR/hostile && rar a -idq -r $TMPDIR/raw-hostile/set.rar tree/d/file)
  GOTG_UNRAR=${pkgs.unrar}/bin/unrar ${probe}/bin/gotg-recipe probe_rar_tree $TMPDIR/raw-hostile $TMPDIR/out/usa.hostile
  [ "$(cat $TMPDIR/out/usa.hostile/game_scarlett_master.exe)" = game ]
  [ -z "$(find $TMPDIR/out/usa.hostile -type l)" ]
  [ ! -e $TMPDIR/out/usa.hostile/abs ]
  [ -z "$(find $TMPDIR /build -name escaped 2>/dev/null)" ]

  # A directory with no rar in it names the step that wanted one.
  raw=$TMPDIR/raw-no-rar && mkdir -p $raw
  if GOTG_UNRAR=${pkgs.unrar}/bin/unrar ${probe}/bin/gotg-recipe probe_rar_tree $raw $TMPDIR/out7/x 2>$TMPDIR/err-rar; then
    echo "a set with no rar must fail" >&2; exit 1
  fi
  grep -q 'gotg-recipe\[unrar-tree\]' $TMPDIR/err-rar

  # unzip leaves a directory cursor; keep-extension must refuse it.
  raw=$TMPDIR/raw-dirext && mkdir -p $raw
  cp $TMPDIR/raw-zip/usa.zelda.zip $raw/
  if ${probe}/bin/gotg-recipe probe_dir_ext $raw $TMPDIR/out5/x 2>$TMPDIR/err3; then
    echo "a directory cursor must fail keep-extension" >&2; exit 1
  fi
  grep -q 'gotg-recipe\[keep-extension\]' $TMPDIR/err3

  # probe_zip only fails on an exported tool by side effect; this
  # names the invariant.
  raw=$TMPDIR/raw-hygiene && mkdir -p $raw
  ${probe}/bin/gotg-recipe probe_hygiene $raw $TMPDIR/out/hygiene

  # An emulator told where to save must find that place existing —
  # ares reports a missing save path as read-only and the progress
  # of the session is lost. The wrapper creates the static prefix
  # of every declared saves glob, and only the static prefix.
  # The SteamOS GL branch can be asked for on any machine: what qa --machine
  # deck relies on to find a Deck-only failure without a Deck.
  grep -qF 'GOTG_FOREIGN_GL' ${probe}/bin/gotg-play
  # Named, not carried: the mesa a machine without GL loads is fetched there
  # (lib/foreign-gl.sh), and was a gigabyte in every closure while it was a
  # dependency.
  mesa=$(cat ${probe}/share/gotg/foreign-gl)
  case "$mesa" in /nix/store/*-mesa-*) ;; *) echo "foreign-gl names no mesa: $mesa" >&2; exit 1 ;; esac
  grep -qF "$mesa/lib/dri" ${probe}/bin/gotg-play
  if grep -q -- '-mesa-' ${pkgs.closureInfo { rootPaths = [ probe ]; }}/store-paths; then
    echo "an environment names its mesa; it must not carry it" >&2
    exit 1
  fi
  grep -qF 'mkdir -p "$state"/saves' ${probe}/bin/gotg-play
  grep -qF 'mkdir -p "$state"/data/probe' ${probe}/bin/gotg-play
  ! grep -F 'probe*' ${probe}/bin/gotg-play | grep -q mkdir

  # recipe.json is what download.sh consults; a migration must not
  # rename a handler on the wire.
  grep -q '"scene_archive"' ${switch}/share/gotg/recipe.json
  grep -q '"single_archive"' ${gamecube}/share/gotg/recipe.json
  grep -q '"single_file"' ${switch}/share/gotg/recipe.json
  grep -q '"scene_archive"' ${packages.env-xboxseries}/share/gotg/recipe.json

  # An update (rar set) and a DLC (loose nsp) attached under extras/, installed
  # as <id>/<id>.<ext> + extras/. The update's rar goes through the same unrar
  # stub, so it "unpacks" to game.xci too.
  raw=$TMPDIR/raw-bundle && mkdir -p $raw/extras/update_1.4.3 $raw/extras/dlc_pack
  touch $raw/group.rar $raw/group.r00 $raw/group.sfv
  touch $raw/extras/update_1.4.3/u.rar $raw/extras/update_1.4.3/u.r00
  printf 'dlc' > $raw/extras/dlc_pack/pack.nsp
  ${switch}/bin/gotg-recipe scene_archive $raw $TMPDIR/out/world.bundle
  [ "$(cat $TMPDIR/out/world.bundle/world.bundle.xci)" = big ]
  [ "$(cat $TMPDIR/out/world.bundle/extras/update_1.4.3-game.xci)" = big ]
  [ "$(cat $TMPDIR/out/world.bundle/extras/dlc_pack-pack.nsp)" = dlc ]
  [ ! -e $TMPDIR/out/world.bundle/extras/update_1.4.3-readme.txt ]
  [ -z "$(ls -A $TMPDIR/out | grep gotg-recipe || true)" ]

  # An update attached after that bundle was installed: only the new release
  # is staged, and it lands beside the ones already there. The game and the
  # earlier update are not touched.
  grep -q '"extras"' ${switch}/share/gotg/recipe.json
  raw=$TMPDIR/raw-topup && mkdir -p $raw/extras/update_1.4.2
  touch $raw/extras/update_1.4.2/u2.rar $raw/extras/update_1.4.2/u2.r00
  ${switch}/bin/gotg-recipe extras $raw $TMPDIR/out/world.bundle
  [ "$(cat $TMPDIR/out/world.bundle/extras/update_1.4.2-game.xci)" = big ]
  [ "$(cat $TMPDIR/out/world.bundle/extras/update_1.4.3-game.xci)" = big ]
  [ "$(cat $TMPDIR/out/world.bundle/world.bundle.xci)" = big ]
  [ -z "$(ls -A $TMPDIR/out | grep gotg-recipe || true)" ]
  # And with nothing installed to join, a refusal rather than a bundle made
  # of extras alone.
  if ${switch}/bin/gotg-recipe extras $raw $TMPDIR/out/world.nothing 2>$TMPDIR/err-topup; then
    echo "extras onto no bundle should fail"; exit 1
  fi
  grep -q "needs an installed bundle" $TMPDIR/err-topup

  # A loose container as the base: pick-base takes the file beside extras/,
  # never a bigger file inside it.
  raw=$TMPDIR/raw-loose && mkdir -p $raw/extras/dlc_big
  printf 'game' > $raw/world.loose.nsp
  printf 'a-much-larger-dlc-file' > $raw/extras/dlc_big/pack.nsp
  ${switch}/bin/gotg-recipe single_file $raw $TMPDIR/out/world.loose
  [ "$(cat $TMPDIR/out/world.loose/world.loose.nsp)" = game ]
  [ "$(cat $TMPDIR/out/world.loose/extras/dlc_big-pack.nsp)" = a-much-larger-dlc-file ]

  # A 3DS cart with its update and DLC CIAs: the launch installs what is in extras/.
  raw=$TMPDIR/raw-3ds && mkdir -p $raw/extras/update_1.1 $raw/extras/dlc_
  printf 'cart' > $raw/usa.cart.3ds
  printf 'update' > $raw/extras/update_1.1/u.cia
  printf 'dlc' > $raw/extras/dlc_/d.cia
  ${threeds}/bin/gotg-recipe single_file $raw $TMPDIR/out/usa.cart
  [ "$(cat $TMPDIR/out/usa.cart/usa.cart.3ds)" = cart ]
  [ "$(cat $TMPDIR/out/usa.cart/extras/update_1.1-u.cia)" = update ]
  [ "$(cat $TMPDIR/out/usa.cart/extras/dlc_-d.cia)" = dlc ]
  grep -q '"extras"' ${threeds}/share/gotg/recipe.json

  # The No-Intro 3DS set: one .3ds in a .zip, unpacked to the bundle Azahar reads.
  raw=$TMPDIR/raw-3ds-zip && mkdir -p $raw
  printf 'cart' > "$TMPDIR/Cart (USA).3ds"
  (cd $TMPDIR && zip -q "$raw/usa.cart.zip" "Cart (USA).3ds")
  GOTG_P7Z=${pkgs._7zz}/bin/7zz ${threeds}/bin/gotg-recipe single_archive $raw $TMPDIR/out/usa.zipped
  [ "$(cat $TMPDIR/out/usa.zipped/usa.zipped.3ds)" = cart ]

  # No extras at all is the common case: a bundle with an empty extras/.
  raw=$TMPDIR/raw-plain && mkdir -p $raw
  touch $raw/group.rar $raw/group.r00
  ${switch}/bin/gotg-recipe scene_archive $raw $TMPDIR/out/world.plain
  [ "$(cat $TMPDIR/out/world.plain/world.plain.xci)" = big ]
  [ -d $TMPDIR/out/world.plain/extras ] && [ -z "$(ls -A $TMPDIR/out/world.plain/extras)" ]

  # An extras release that unpacks to no container is a refusal, whole.
  raw=$TMPDIR/raw-hollow-extra && mkdir -p $raw/extras/dlc_nothing
  touch $raw/group.rar $raw/group.r00
  printf 'x' > $raw/extras/dlc_nothing/readme.txt
  if ${switch}/bin/gotg-recipe scene_archive $raw $TMPDIR/out6/x 2>$TMPDIR/err-extra; then
    echo "an extras release without a container must fail" >&2; exit 1
  fi
  grep -q 'gotg-recipe\[collect-extras\]' $TMPDIR/err-extra
  [ ! -e $TMPDIR/out6/x ]

  # A HarbourMasters archive is the port version's: 2Ship 5.0 met 4.0.2's
  # mm.o2r with a modal "Outdated ROM Archive" no pad could dismiss. One
  # stamped with another version, or with none, is extracted again.
  harkinian() {
    rm -f $TMPDIR/hk/probe/ran
    (
      export XDG_DATA_HOME=$TMPDIR/hk target=$TMPDIR/hk-rom.z64
      ${harkinianProbe.preLaunch}
    )
  }
  mkdir -p $TMPDIR/hk/probe && printf 'rom' > $TMPDIR/hk-rom.z64
  touch $TMPDIR/hk/probe/probe.o2r
  harkinian
  [ -e $TMPDIR/hk/probe/ran ] || { echo "an unstamped archive must be extracted again" >&2; exit 1; }
  [ "$(cat $TMPDIR/hk/probe/.gotg-archive-version)" = 2.0 ]
  harkinian
  [ ! -e $TMPDIR/hk/probe/ran ] || { echo "an archive of this version must be kept" >&2; exit 1; }
  [ -e $TMPDIR/hk/probe/probe.o2r ] && [ ! -e $TMPDIR/hk/probe/gotg-extract.z64 ]
  printf '1.0' > $TMPDIR/hk/probe/.gotg-archive-version
  harkinian
  [ -e $TMPDIR/hk/probe/ran ] || { echo "an archive of another version must be extracted again" >&2; exit 1; }

  # A save picked from the overlay: the game stops, the wrapper pushes what
  # was played, restores the pick and starts the game again as the same
  # process -- the one danstick's session hangs off -- and the game's own
  # status is what it finally ends with.
  cat > $TMPDIR/bin/fake-client <<'EOF'
  #!${pkgs.runtimeShell}
  echo "$*" >> "$PROBE_LOG.client"
  EOF
  chmod +x $TMPDIR/bin/fake-client
  export PROBE_LOG=$TMPDIR/restart/log GOTG_ENV_STATE=$TMPDIR/restart/state
  mkdir -p $TMPDIR/restart/session
  rc=0
  GOTG_SESSION_DIR=$TMPDIR/restart/session GOTG_SESSION_CLIENT=$TMPDIR/bin/fake-client \
    ${restartProbe}/bin/gotg-play $TMPDIR/rom.z64 || rc=$?
  [ "$rc" = 7 ] || { echo "the game's own status must come out, got $rc" >&2; exit 1; }
  [ "$(grep -c run $PROBE_LOG)" = 2 ] || { echo "a picked save must start the game again" >&2; exit 1; }
  [ "$(sed -n 1p $PROBE_LOG.client)" = "saves push env-n64-usa_probe" ]
  [ "$(sed -n 2p $PROBE_LOG.client)" = "saves restore env-n64-usa_probe remote:3" ]
  [ ! -e $TMPDIR/restart/session/restart ]
  [ -s $TMPDIR/restart/session/game.pid ]
  [ ! -e $TMPDIR/restart/session/defaults ] || { echo "only a port offers its controls back" >&2; exit 1; }

  # `defaults` is no save: nothing is pushed or restored, preLaunch sees the
  # ask once, and the game never does.
  rm -f $PROBE_LOG $PROBE_LOG.client $PROBE_LOG.restarted
  rc=0
  GOTG_SESSION_DIR=$TMPDIR/restart/session GOTG_SESSION_CLIENT=$TMPDIR/bin/fake-client \
    ${defaultsProbe}/bin/gotg-play $TMPDIR/rom.z64 || rc=$?
  [ "$rc" = 7 ]
  [ -e $TMPDIR/restart/session/defaults ]
  [ "$(cat $PROBE_LOG)" = "$(printf 'pre \nrun \npre 1\nrun ')" ] || { cat $PROBE_LOG >&2; exit 1; }
  [ ! -e $PROBE_LOG.client ] || { echo "a controls reset must not touch the saves" >&2; exit 1; }
  rm -f $TMPDIR/restart/session/defaults

  # No session -- the environment run by hand, out of the store -- is the
  # plain exec it always was: one run, nobody asked to restore anything.
  rm -f $PROBE_LOG $PROBE_LOG.client $PROBE_LOG.restarted
  rc=0
  ${restartProbe}/bin/gotg-play $TMPDIR/rom.z64 || rc=$?
  [ "$rc" = 7 ] && [ "$(grep -c run $PROBE_LOG)" = 1 ] && [ ! -e $PROBE_LOG.client ]

  # Stopped from outside with nothing picked -- the exit hold, the menu's
  # Exit -- the game goes and the wrapper with it, not into a loop.
  rm -f $PROBE_LOG
  PROBE_MODE=sleep GOTG_SESSION_DIR=$TMPDIR/restart/session GOTG_SESSION_CLIENT=$TMPDIR/bin/fake-client \
    ${restartProbe}/bin/gotg-play $TMPDIR/rom.z64 &
  wrapper=$!
  for _ in $(seq 100); do [ -s $TMPDIR/restart/session/game.pid ] && grep -q run $PROBE_LOG 2>/dev/null && break; sleep 0.05; done
  game=$(cat $TMPDIR/restart/session/game.pid)
  kill -TERM $wrapper
  rc=0; wait $wrapper || rc=$?
  ! kill -0 $game 2>/dev/null || { echo "the game must stop with its wrapper" >&2; exit 1; }
  [ "$(grep -c run $PROBE_LOG)" = 1 ]

  touch $out
''
