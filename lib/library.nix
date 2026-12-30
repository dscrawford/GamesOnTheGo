# A library: every game in a catalog as something `nix run` runs.
#
#   nix run gotg#n64.usa.donkey_kong_64             platform.region.game
#   nix run gotg#usa.donkey_kong_64                 an id on one platform only
#   nix run gotg#n64.usa.legend_of_zelda_ocarina_of_time_rev2.rando
#
# A game is a small app that runs `gotg launch --spec` with its spec baked in:
# the catalog entry, the server, where its bytes are, and its environment --
# which is a dependency of the app, so Nix builds it and nothing at launch
# does. Everything else a launch does is the client's, unchanged (cmd-launch.sh).
#
# Lazy: the catalog is read whole to know the names, and a game's app -- and
# its environment -- is evaluated only when that game is asked for. A game
# with no environment is an attribute that says so when it is run, not an
# error for everyone else's evaluation. See docs/nix-games.md.
{
  lib,
  catalogLib,
}:
{
  # pkgs: the system's nixpkgs; envs: the flake's env-* packages; gotg: the
  # client that launches; envDir: the environment files the resolver reads;
  # server: where the library is (the token this machine holds is for it);
  # catalog: the catalog file, as pinned by the library flake's input.
  forSystem =
    {
      pkgs,
      envs,
      gotg,
      envDir,
      server,
      catalog,
      # { game, program, name, gotg, server } -> one file that runs without Nix
      # (nix/portable.nix); null where the caller has no way to make one.
      portable ? null,
      # { name, fields, facet, launcher } -> the game as a Windows zip
      # (nix/windows/bundle.nix); null where the caller has none.
      windows ? null,
      # gotg.exe, cross-built (rust/gotg-launch.nix); null until there is one.
      windowsLauncher ? null,
    }:
    let
      data = catalogLib.read catalog;
      filesUrls = lib.unique ((data.files_urls or [ ]) ++ lib.optional (data ? files_url) data.files_url);

      # A client in the closure would rebuild every rooted game on each gotg
      # commit: GOTG_BIN (the dev shell, or whoever ran `gotg play`), else the app root.
      clientShim = pkgs.writeShellScript "gotg-launch-client" ''
        spec="$1"
        shift
        client="''${GOTG_BIN:-}"
        if [[ -z "$client" || ! -x "$client" ]]; then
          client="''${GOTG_STATE_DIR:-''${XDG_STATE_HOME:-$HOME/.local/state}/gotg}/app/bin/gotg"
        fi
        if [[ ! -x "$client" ]]; then
          echo "gotg: no client at $client; run: nix run <library>#update" >&2
          exit 127
        fi
        exec "$client" launch --spec "$spec" "$@"
      '';

      app =
        game: variant:
        let
          chosen = catalogLib.envFor {
            inherit envDir variant;
            inherit (game) platform id;
          };
          suffix = lib.optionalString (variant != null) ".${variant}";
          name = "${game.platform}.${game.id}${suffix}";
          env =
            envs.${chosen.attr} or (throw "${name}: ${chosen.attr} is not an environment this flake builds");
          fields = {
            version = 1;
            server = lib.removeSuffix "/" server;
            files_urls = filesUrls;
            inherit (chosen) attr;
            variant = if variant == null then "" else variant;
            output = name;
            env = "${env}";
            game = builtins.removeAttrs game [ "path" ];
            # Other games this one is built from (machinery/lib.nix `requires`),
            # as catalog entries: the client has no catalog to look them up in.
            requires = map (
              r:
              let
                found = lib.findFirst (g: "${g.platform}/${g.id}" == r.game) null data.games;
              in
              if found == null then
                throw "${name}: needs ${r.game}, which this catalog does not have"
              else
                builtins.removeAttrs found [ "path" ]
            ) (env.gotgRequires or [ ]);
          };
          spec = pkgs.writeText "gotg-spec-${name}.json" (builtins.toJSON fields);
          program = "gotg-${builtins.replaceStrings [ "." ] [ "-" ] name}";
          launcher = pkgs.writeShellApplication {
            name = program;
            text = ''
              exec ${gotg}/bin/gotg launch --spec ${spec} "$@"
            '';
          };
          # The program, and the spec beside it at share/gotg/spec.json: a
          # client finds an environment's store path from the games built
          # here by reading these, with no evaluation (env_root).
          output =
            pkgs.runCommand "gotg-game-${name}"
              {
                meta = {
                  mainProgram = program;
                  description = "${game.title or game.id} (${game.platform})${
                    lib.optionalString (variant != null) ", ${variant}"
                  }";
                };
              }
              ''
                mkdir -p $out/bin $out/share/gotg
                ln -s ${launcher}/bin/${program} $out/bin/${program}
                ln -s ${spec} $out/share/gotg/spec.json
              '';
          # What games/ roots; `nix run` keeps `output`, with its pinned client.
          rooted =
            pkgs.runCommand "gotg-game-${name}"
              {
                inherit (output) meta;
                preferLocalBuild = true;
                allowSubstitutes = false;
              }
              ''
                mkdir -p $out/bin $out/share/gotg
                printf '#!%s\nexec %s %s "$@"\n' ${pkgs.runtimeShell} ${clientShim} ${spec} >$out/bin/${program}
                chmod +x $out/bin/${program}
                ln -s ${spec} $out/share/gotg/spec.json
              '';
        in
        if chosen ? error then
          throw "${name}: ${chosen.error}"
        else
          # The spec rides along as an attribute too: what a game would launch,
          # readable without building it (checks.library, `nix eval`).
          output
          // {
            gotgSpec = fields;
            # The file itself, for `gotg qa --spec`: the very spec this game
            # launches with.
            gotgSpecFile = spec;
            gotgRoot = rooted;
          }
          // lib.optionalAttrs (windows != null) {
            # The game as a zip that plays on Windows (docs/windows.md). Its
            # facet rides in the environment's passthru, so nothing here moves
            # a Linux drvPath; asking for a game with no facet says why.
            gotgWindows = windows {
              inherit name fields;
              facet =
                env.gotgWindows or {
                  supported = false;
                  reason = "${chosen.attr} predates Windows facets";
                };
              launcher = windowsLauncher;
            };
          }
          // lib.optionalAttrs (portable != null) {
            # One file that runs without Nix, for the ports store (`gotg port push`).
            gotgPortable = portable {
              game = output;
              inherit program name gotg;
              server = fields.server;
            };
          };

      # A game, with its variants -- and `emulate`, for one that has a file of
      # its own -- as attributes of it. Still a derivation: `nix run` on the
      # game runs the game.
      withVariants =
        game:
        let
          variants =
            catalogLib.variantsOf {
              inherit envDir;
              inherit (game) platform id;
            }
            # A composite has no file of its own for the emulator to run.
            ++ lib.optional (
              (game.handler or "") != "composite"
              && builtins.pathExists (envDir + "/games/${game.platform}/${game.id}.nix")
            ) "emulate";
        in
        app game null // lib.genAttrs variants (app game);

      byPlatform = catalogLib.tree withVariants data.games;
      # The short forms, without shadowing a platform: a region named like one
      # would turn `gotg#nes...` into something else.
      short = removeAttrs (catalogLib.unique withVariants data.games) (builtins.attrNames byPlatform);
      # Marked for `nix search <library> zelda`, which walks only the sets
      # that ask: that is the list a library has, now that the client has
      # none. A game's variants hang off the game and are not walked.
      searchable = lib.mapAttrs (_: lib.recurseIntoAttrs);
    in
    searchable (lib.mapAttrs (_: searchable) byPlatform) // searchable short;
}
