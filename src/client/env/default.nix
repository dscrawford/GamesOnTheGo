# Every launchable environment, discovered from the files next to this one.
#
#   <platform>.nix              the base environment for a platform
#   games/<platform>/<id>.nix   settings for one game, merged over that base
#
# The attribute names are the contract with the CLI: `gotg play` works out
# "env-<platform>" or "env-<platform>-<id>" from the catalog entry and the names
# of these files alone, so nothing is evaluated until an environment is actually
# missing and has to be built.
{
  pkgs,
  lib ? pkgs.lib,
  # danstick's launcher, for the one environment that has to sandbox the game
  # itself. Optional so this file still evaluates from a checkout with no
  # flake inputs -- the split-screen variants are what need it, and they say
  # so by failing to build rather than by launching a game with no isolation.
  danstick-rs ? null,
  # The SDL enumerator, for the one environment that has to ask what a game
  # will see rather than what the session can see. Optional for the same
  # reason as danstick-rs above.
  gotg-pads ? null,
  # Tools this project packages itself, for environments that need something
  # nixpkgs does not carry -- nix/tools.nix, which the flake's own packages are
  # built from too, so an environment names the derivation the flake exposes.
  # Passed alongside pkgs so an env file never has to reach back up the tree
  # with a relative path.
  tools ? (import ../../../nix/tools.nix { inherit pkgs; }).tools,
}:

let
  mkEnv = import ./machinery/lib.nix { inherit pkgs lib; };
  helpers = import ./machinery/helpers.nix { inherit pkgs lib; };

  gotgPkgs = tools // {
    inherit danstick-rs gotg-pads;
  };

  nixNames =
    dir:
    lib.mapAttrsToList (n: _: lib.removeSuffix ".nix" n) (
      lib.filterAttrs (n: t: t == "regular" && lib.hasSuffix ".nix" n) (builtins.readDir dir)
    );

  # Every file here but these two is a platform. The machinery (lib.nix,
  # helpers.nix, steps.nix) lives in machinery/, which this scan does not
  # enter, so a new helper cannot become a "platform" whose evaluation fails
  # -- as foreign-gl did, taking `nix flake check` and checks.environments
  # with it. foreign-gl.nix stays here only because the client, the picker,
  # the overlay and the QA tools import it by this path.
  platforms = lib.subtractLists [
    "default"
    "foreign-gl"
  ] (nixNames ./.);

  # Another emulator for a whole platform, beside its own:
  # alternatives/<platform>/<name>.nix. Every environment of the platform gets
  # a twin on it, "<attr>-<name>".
  altsFor =
    platform:
    let
      dir = ./alternatives + "/${platform}";
    in
    if builtins.pathExists dir then nixNames dir else [ ];

  baseFor = platform: baseFrom (./. + "/${platform}.nix");

  baseFrom =
    file:
    import file {
      inherit
        pkgs
        lib
        helpers
        gotgPkgs
        ;
    };

  gamesFor =
    platform:
    let
      dir = ./games + "/${platform}";
    in
    if builtins.pathExists dir then nixNames dir else [ ];

  # An id holds exactly one dot, which would be read as an attribute path
  # separator in a flake reference, so it becomes an underscore. Since the dot is
  # always in the region prefix, no two ids can collapse onto the same name.
  #
  # That same rule makes variants unambiguous: a filename with a *second* dot is
  # "<id>.<variant>", because an id can never contain one. So
  # usa.super_mario_sunshine.bse.nix is the bse variant of that game, reachable
  # as `gotg play usa.super_mario_sunshine bse`.
  splitGame =
    name:
    let
      parts = lib.splitString "." name;
    in
    {
      id = lib.concatStringsSep "." (lib.take 2 parts);
      variant = if lib.length parts > 2 then lib.elemAt parts 2 else null;
    };

  attrFor =
    platform: id: variant:
    "env-${platform}-${lib.replaceStrings [ "." ] [ "_" ] id}"
    + lib.optionalString (variant != null) "-${variant}";

  # A game states only what it changes. Shallow, because `emulator` is a
  # derivation and a recursive merge would splice two of them together; the two
  # attributes a game is likely to want to add to rather than replace are merged
  # by hand.
  #
  # The Windows facet is the exception to "a game states only what it
  # changes": a patch that touches how the game *starts* and says nothing of
  # Windows drops the platform's facet rather than inheriting one that would
  # start the wrong program, or the right one without the game's settings
  # (docs/windows.md, "Inheritance fails safe").
  launchFields = [
    "emulator"
    "bin"
    "args"
    "preLaunch"
    "env"
    "configFiles"
    "path"
    "isolate"
    "ownsSession"
    "nativePort"
    "fullscreenFlag"
  ];
  # By value: a patch written `base // { ... }` carries every field of the
  # base, its facet included, and only what it changed counts.
  windowsOf =
    base: patch:
    let
      differs = f: patch ? ${f} && patch.${f} != (base.${f} or null);
      touched = lib.filter differs launchFields;
      copied = lib.all (n: patch ? ${n}) (lib.attrNames base);
    in
    if patch ? windows && !(copied && !differs "windows") then
      patch.windows
    else if touched == [ ] then
      base.windows or null
    else if (base.windows or null) == null then
      null
    else
      {
        reason = "this game changes ${lib.concatStringsSep ", " touched} and states no Windows facet of its own";
      };

  merge =
    base: patch:
    base
    // patch
    // lib.optionalAttrs (base ? windows || patch ? windows) {
      windows = windowsOf base patch;
    }
    // lib.optionalAttrs (base ? env || patch ? env) {
      # A null takes the platform's variable out (a port that runs no Proton).
      env = lib.filterAttrs (_: v: v != null) ((base.env or { }) // (patch.env or { }));
    }
    // lib.optionalAttrs (base ? configFiles || patch ? configFiles) {
      configFiles = (base.configFiles or { }) // (patch.configFiles or { });
    }
    # The platform's overlay rows drive its emulator; a port answers none.
    // lib.optionalAttrs (patch ? emulator && !(patch ? overlaySettings)) {
      overlaySettings = { };
    };

  # A platform's legacy locations are written for the whole platform — ares kept
  # every SNES save in ~/Games/snes, so the glob is "*.ram". Inherited unchanged
  # by a game with an environment of its own, that would have
  # env-snes-world_super_metroid adopt every SNES save on the machine and then
  # push them all as its own. Narrow the filename to the game, which is what the
  # save is named after; entries that are whole directories rather than globs —
  # the Harkinian ports' — have nothing to narrow and are left alone.
  scopeLegacyToGame =
    id: paths:
    map (entry: entry // { from = lib.replaceStrings [ "/*." ] [ "/${id}." ] entry.from; }) paths;

  # What a platform says beyond mkEnv's arguments. `setup` is the platform's
  # own preLaunch, which a game's preLaunch adds to rather than replaces.
  # RetroArch finds a game's row of its options table by gameKey, the game
  # file's name; a platform environment goes by the id the launch names.
  finish =
    attrs:
    removeAttrs attrs [
      "setup"
      "expansionPakArgs"
      "retroarch"
      "prefers"
      "gameKey"
    ]
    // lib.optionalAttrs (attrs ? setup || attrs ? preLaunch) {
      preLaunch = (attrs.setup or "") + "\n" + (attrs.preLaunch or "");
    }
    // lib.optionalAttrs (attrs ? retroarch && attrs ? gameKey) {
      env = (attrs.env or { }) // {
        GOTG_GAME_KEY = attrs.gameKey;
      };
    };

  # A twin plays the save set of the environment it twins (savesOf), with
  # the same globs, so both emulators read and push one set.
  twin =
    alt: own: other:
    other
    // {
      name = "${own.name}-${alt}";
      savesOf = own.savesOf or own.name;
      saves = own.saves or [ ];
      saveSettings = own.saveSettings or [ ];
      saveExcludes = own.saveExcludes or [ ];
    };

  gameAttrs =
    platform: given: fileName:
    let
      inherit (splitGame fileName) id variant;

      # A variant builds on the game's own environment when it has one, and on
      # the platform otherwise — so a mod inherits whatever the plain game
      # already established rather than restating it. `onPlatform = true` opts
      # out: a ROM hack of a game whose plain environment is a native port
      # (Smash Remix beside BattleShip) needs the emulator, not the port.
      plainFile = ./games + "/${platform}/${id}.nix";
      patchFile = ./games + "/${platform}/${fileName}.nix";
      args = {
        inherit
          pkgs
          lib
          helpers
          gotgPkgs
          ;
      };
      # Asked of the file over the platform: a file built as `base // ...`
      # would recurse if asked over the base this answer picks.
      asked = import patchFile (args // { base = given; });
      onPlatform = asked.onPlatform or false;
      # `prefers.<alt> = "<why>"`: the game runs on that alternative, by default
      # too, and says why at each launch.
      preferred = lib.findFirst (alt: (asked.prefers or { }) ? ${alt}) null (altsFor platform);
      platformBase =
        if preferred == null then given else baseFrom (./alternatives + "/${platform}/${preferred}.nix");
      base =
        if onPlatform then
          platformBase
        else if variant != null && builtins.pathExists plainFile then
          merge platformBase (
            import plainFile {
              inherit
                pkgs
                lib
                helpers
                gotgPkgs
                ;
              base = platformBase;
            }
          )
        else
          platformBase;

      patch = removeAttrs (import patchFile (args // { inherit base; })) [ "onPlatform" ];
      merged = merge base patch;
    in
    merged
    // lib.optionalAttrs (preferred != null) {
      setup = ''
        echo ${lib.escapeShellArg "gotg: ${attrFor platform id variant} runs on ${preferred}: ${asked.prefers.${preferred}}"} >&2
      ''
      + (merged.setup or "");
    }
    // {
      name = attrFor platform id variant;
      gameKey = fileName;
      legacyPaths = scopeLegacyToGame id (merged.legacyPaths or [ ]);
    };
  # One save set read two ways would be a pull refused, or a save left out.
  checkSavesOf =
    envs:
    lib.mapAttrs (
      attr: drv:
      let
        m = drv.savesManifest;
        owner =
          envs.${m.savesOf} or (throw "${attr}: savesOf names ${m.savesOf}, which is not an environment");
        o = owner.savesManifest;
        same = k: (m.${k} or [ ]) == (o.${k} or [ ]);
      in
      if !(m ? savesOf) then
        drv
      else if o ? savesOf then
        throw "${attr}: savesOf names ${m.savesOf}, which plays another environment's saves itself"
      else if !(same "saves" && same "settings" && same "excludes") then
        throw "${attr}: its saves, saveSettings and saveExcludes must be those of ${m.savesOf}, whose saves it plays"
      else
        drv
    ) envs;
in
checkSavesOf (
  lib.listToAttrs (
    lib.concatMap (
      platform:
      let
        plain = baseFor platform // {
          name = "env-${platform}";
        };
        games = map (gameAttrs platform (baseFor platform)) (gamesFor platform);
        # A game that runs something else (a native port), or runs the
        # alternative already (prefers), keeps running it
        # under the twin's name, with its own state, so that "<attr>-<alt>"
        # always names an environment and the client never has to ask.
        twins = lib.concatMap (
          alt:
          let
            altBase = baseFrom (./alternatives + "/${platform}/${alt}.nix");
            onAlt = map (gameAttrs platform altBase) (gamesFor platform);
          in
          [ (lib.nameValuePair "env-${platform}-${alt}" (twin alt plain altBase)) ]
          ++ lib.zipListsWith (
            own: other:
            lib.nameValuePair "${own.name}-${alt}" (
              if (own.prefers or { }) ? ${alt} then
                own
              else if other.emulator == altBase.emulator then
                twin alt own other
              else
                own
            )
          ) games onAlt
        ) (altsFor platform);
      in
      map (attrs: lib.nameValuePair attrs.name (mkEnv (finish attrs))) ([ plain ] ++ games)
      ++ map (p: lib.nameValuePair p.name (mkEnv (finish p.value))) twins
    ) platforms
  )
)
