# The programs this project packages itself because nixpkgs does not carry
# them (or carries them without a patch the ports need), and the SDL cut they
# share. Two things need exactly this set: the flake's `packages`
# (nix/packages.nix) and the environments in src/client/env, whose game files
# name them as `gotgPkgs`; built apart, a bare
# `import src/client/env { inherit pkgs; }` quietly got a second copy.
#
# Only what a derivation of ours is made of: danstick and the gotg-pads
# enumerator come from the flake's inputs and outputs, so the callers add them.
{ pkgs }:
let
  # The ports patched onto nixpkgs take an SDL cut to what a game uses; see
  # pkgs/sdl3.nix for what that leaves out and what it saved.
  sdl3s = pkgs.callPackage ../pkgs/sdl3.nix { };
in
{
  inherit sdl3s;

  # Environments name these as `gotgPkgs.<name>`, passed alongside pkgs so an
  # env file never has to reach back up the tree with a relative path.
  tools = {
    # Donkey Kong 64: Recompiled -- not in nixpkgs, though its siblings
    # zelda64recomp and n64recomp are.
    dk64recomp = pkgs.callPackage ../pkgs/dk64recomp { SDL2 = sdl3s.sdl2; };
    # Snowboard Kids 2: Recompiled -- the same N64Recomp/RT64 stack as
    # dk64recomp, and likewise not in nixpkgs.
    snowboardkids2recomp = pkgs.callPackage ../pkgs/snowboardkids2recomp { SDL2 = sdl3s.sdl2; };
    # Banjo: Recompiled -- the same N64Recomp/RT64 stack; USA 1.0 only.
    banjorecomp = pkgs.callPackage ../pkgs/banjorecomp { SDL2 = sdl3s.sdl2; };
    # BM64Recompiled (Bomberman 64) -- the same N64Recomp/RT64 stack; USA only.
    bm64recomp = pkgs.callPackage ../pkgs/bm64recomp { SDL2 = sdl3s.sdl2; };
    # BMHeroRecompiled (Bomberman Hero) -- the same N64Recomp/RT64 stack; USA only.
    bmherorecomp = pkgs.callPackage ../pkgs/bmherorecomp { SDL2 = sdl3s.sdl2; };
    # BM64U2Recompiled (Bomberman 64: The Second Attack!) -- the same stack; US 2.0 only.
    bm64u2recomp = pkgs.callPackage ../pkgs/bm64u2recomp { SDL2 = sdl3s.sdl2; };
    # Mega Man 64: Recompiled -- the same N64Recomp/RT64 stack; USA 1.0 only.
    megaman64recomp = pkgs.callPackage ../pkgs/megaman64recomp { SDL2 = sdl3s.sdl2; };
    # Hybrid Heaven: Recompiled -- the same N64Recomp/RT64 stack; USA only.
    hybridheavenrecomp = pkgs.callPackage ../pkgs/hybridheavenrecomp { SDL2 = sdl3s.sdl2; };
    # Banjo-Tooie: Recompiled -- the same N64Recomp/RT64 stack; USA only.
    banjotooierecomp = pkgs.callPackage ../pkgs/banjotooierecomp { SDL2 = sdl3s.sdl2; };
    # DinoTale (Yoshi's Story) -- the same N64Recomp/RT64 stack; USA (En,Ja) only.
    dinotale = pkgs.callPackage ../pkgs/dinotale { SDL2 = sdl3s.sdl2; };
    # Conker's Bad Fur Day: Reloaded -- the same N64Recomp/RT64 stack; USA only.
    conkerbfdreloaded = pkgs.callPackage ../pkgs/conkerbfdreloaded { SDL2 = sdl3s.sdl2; };
    # HALBERD (Kirby 64) -- N64Recomp/RT64, recompiled from the ROM at start; USA only.
    halberd = pkgs.callPackage ../pkgs/halberd { SDL2 = sdl3s.sdl2; };
    # Jet Force Gemini: Recompiled -- the same N64Recomp/RT64 stack; USA only.
    jetforcegeminirecomp = pkgs.callPackage ../pkgs/jetforcegeminirecomp { SDL2 = sdl3s.sdl2; };
    # F-Zero X: Recompiled -- the same N64Recomp/RT64 stack (n64hub); USA only.
    fzeroxrecomp = pkgs.callPackage ../pkgs/fzeroxrecomp { SDL2 = sdl3s.sdl2; };
    # Mario Golf: Recompiled -- the same n64hub N64Recomp/RT64 stack; USA only.
    mariogolfrecomp = pkgs.callPackage ../pkgs/mariogolfrecomp { SDL2 = sdl3s.sdl2; };
    # Excitebike 64: Recompiled -- the same n64hub N64Recomp/RT64 stack; USA Rev 1 only.
    excitebike64recomp = pkgs.callPackage ../pkgs/excitebike64recomp { SDL2 = sdl3s.sdl2; };
    # Rayman 2: Recompiled -- the same n64hub N64Recomp/RT64 stack; USA only.
    rayman2recomp = pkgs.callPackage ../pkgs/rayman2recomp { SDL2 = sdl3s.sdl2; };
    # Snowboard Kids: Recompiled -- the first game, same author and stack.
    snowboardkidsrecomp = pkgs.callPackage ../pkgs/snowboardkidsrecomp { SDL2 = sdl3s.sdl2; };
    # Harvest Moon 64: Recompiled, on the same stack.
    hm64recomp = pkgs.callPackage ../pkgs/hm64recomp { SDL2 = sdl3s.sdl2; };
    # Mario Party Trinity: Recompiled -- MP1, MP2 and MP3 as one game, on the same stack.
    mariopartytrinityrecomp = pkgs.callPackage ../pkgs/mariopartytrinityrecomp { SDL2 = sdl3s.sdl2; };
    # Pokémon Snap: Snap64 Recomp, on the same stack.
    snap64recomp = pkgs.callPackage ../pkgs/snap64recomp { SDL2 = sdl3s.sdl2; };
    # Blast Corps: Recompiled -- the same N64Recomp/RT64 stack; USA v1.1 only.
    blastcorpsrecomp = pkgs.callPackage ../pkgs/blastcorpsrecomp { SDL2 = sdl3s.sdl2; };
    # Goemon 64: Recompiled -- Mystical Ninja Starring Goemon on the same stack; USA only.
    goemon64recomp = pkgs.callPackage ../pkgs/goemon64recomp { SDL2 = sdl3s.sdl2; };
    # SotE-Recomp (Star Wars: Shadows of the Empire) -- N64Recomp/RT64; USA Rev 2 only.
    soterecomp = pkgs.callPackage ../pkgs/soterecomp { SDL2 = sdl3s.sdl2; };
    # Wave Race 64: Recompiled, on SDL2 proper (see its sdl2.nix).
    waverace64recomp = pkgs.callPackage ../pkgs/waverace64recomp {
      SDL2 = pkgs.callPackage ../pkgs/waverace64recomp/sdl2.nix { };
    };
    # Super Smash Bros. (N64) -- the libultraship port, not a recomp.
    battleship = pkgs.callPackage ../pkgs/battleship { SDL2 = sdl3s.sdl2; };
    # Paper Mario -- PaperBoat, Harbour Masters' libultraship port.
    paperboat = pkgs.callPackage ../pkgs/paperboat { SDL2 = sdl3s.sdl2; };
    # Its asset extractor, run by the launch instead of PaperBoat's wizard.
    paperboat-torch = pkgs.callPackage ../pkgs/paperboat-torch { };
    # Mario Kart 64 -- SpaghettiKart, Harbour Masters' libultraship port.
    spaghettikart = pkgs.callPackage ../pkgs/spaghettikart { SDL2 = sdl3s.sdl2; };
    # Its asset extractor, run by the launch instead of the port's popups.
    spaghettikart-torch = pkgs.callPackage ../pkgs/spaghettikart-torch { };
    # Star Fox 64 -- Starship, nixpkgs' package with its Torch kept; see the package.
    starship = pkgs.callPackage ../pkgs/starship { SDL2 = sdl3s.sdl2; };
    # Pikmin -- the native port off the projectPiki decompilation.
    open-nectar = pkgs.callPackage ../pkgs/open-nectar { };
    # Super Smash Bros. Melee -- the native port off doldecomp/melee.
    melee-pc = pkgs.callPackage ../pkgs/melee-pc { };
    # The SpongeBob SquarePants Movie -- TSSM Dehydrated, the native port off the TSSM decomp.
    tssm-dehydrated = pkgs.callPackage ../pkgs/tssm-dehydrated { };
    # Sly Cooper 1, 2 and 3 -- SafeHouse, the native ports off the Sly decomps.
    safehouse = pkgs.callPackage ../pkgs/safehouse { };
    # Rampage: Total Destruction -- RampageRE, the native port off the PS2 game.
    rampagere = pkgs.callPackage ../pkgs/rampagere { };
    # ICO -- ico-pc, the native port off the ico decompilation.
    ico-pc = pkgs.callPackage ../pkgs/ico-pc { };
    # Burnout 3: Takedown -- burnout3-native, the native port off its decomp.
    burnout3 = pkgs.callPackage ../pkgs/burnout3 { };
    # Tekken Tag Tournament -- the native port off TekkenTagDecomp.
    tekkentag = pkgs.callPackage ../pkgs/tekkentag { };
    # Crash Bandicoot: The Wrath of Cortex -- NuWorld, the native port off its decomp.
    crashwoc = pkgs.callPackage ../pkgs/crashwoc { };
    # Ratchet & Clank and Going Commando -- OpenRAC, the native ports off the R&C decomps.
    openrac = pkgs.callPackage ../pkgs/openrac { };
    # Jak and Daxter, Jak II and Jak 3 -- OpenGOAL, the native ports off jak-project.
    opengoal = pkgs.callPackage ../pkgs/opengoal { };
    # Dragon Ball Z: Budokai Tenkaichi 3 -- Tenkaichi3Decomp, the native port off its decomp.
    tenkaichi3 = pkgs.callPackage ../pkgs/tenkaichi3 { SDL3 = sdl3s.game; };
    # Fatal Frame -- MikuPan, the native port off the Himuro decomp.
    mikupan = pkgs.callPackage ../pkgs/mikupan { };
    # Persona 3 FES -- Orpheus, the native port off p3fes-decomp.
    orpheus = pkgs.callPackage ../pkgs/orpheus { };
    # Animal Crossing -- Nookery, the native port off ac-decomp.
    nookery = pkgs.callPackage ../pkgs/nookery { };
    # Its online-play fork, the Windows release under Wine; see the package.
    acgc-mp = pkgs.callPackage ../pkgs/acgc-mp { };
    # Mario Party 4 -- Party Board, the native port off the marioparty4 decomp.
    partyboard = pkgs.callPackage ../pkgs/partyboard { };
    # Paper Mario: The Thousand-Year Door -- Paper Cut, the native port off the TTYD decomp.
    papercut = pkgs.callPackage ../pkgs/papercut { };
    # Diddy Kong Racing -- DKR-R, an N64Recomp port with its own launcher.
    dkr-r = pkgs.callPackage ../pkgs/dkr-r {
      SDL2 = sdl3s.sdl2;
      sdl3 = sdl3s.game;
    };
    # Rocket: Robot on Wheels -- Rocket-R, an N64Recomp port with its own launcher.
    rocket-r = pkgs.callPackage ../pkgs/rocket-r { SDL2 = sdl3s.sdl2; };
    # GoldenEye 007 -- Project Midas, the native port off the GE decomp.
    project-midas = pkgs.callPackage ../pkgs/project-midas { sdl3 = sdl3s.game; };
    # Twilight Princess -- Dusklight, the native port off the zeldaret/tp decomp.
    dusklight = pkgs.callPackage ../pkgs/dusklight { };
    # Super Mario Strikers -- Strikers, the native port off the smstrikers decomp.
    strikers = pkgs.callPackage ../pkgs/strikers { };
    # F-Zero GX -- fzero-gx-pc, the native port off the fzero-gx-decomp decomp.
    fzero-gx-pc = pkgs.callPackage ../pkgs/fzero-gx-pc { };
    # Star Fox: Assault -- the static recompilation of the GameCube disc.
    sfa-recomp = pkgs.callPackage ../pkgs/sfa-recomp { };
    # Fire Emblem: Path of Radiance -- fepor-recomp, a static recompilation.
    fepor-recomp = pkgs.callPackage ../pkgs/fepor-recomp { sdl3 = sdl3s.game; };
    # Sonic Adventure 2: Battle -- SA2B Recompiled, a static recomp of the GameCube disc.
    sa2b-recompiled = pkgs.callPackage ../pkgs/sa2b-recompiled { };
    # Rogue Squadron III: Rebel Strike -- Red Three, the static recomp of the USA disc.
    redthree = pkgs.callPackage ../pkgs/redthree { };
    # Mario Kart: Double Dash!! -- MKDD-NX, the static recompilation.
    mkdd-nx = pkgs.callPackage ../pkgs/mkdd-nx { };
    # Pokémon Colosseum -- the port Orre Launcher builds, off the pkmn-colosseum decomp.
    colo-port = pkgs.callPackage ../pkgs/colo-port { SDL2 = sdl3s.sdl2; };
    # Luigi's Mansion -- Luigi's Mansion Recompiled, the static recomp built from the disc.
    lmrecomp = pkgs.callPackage ../pkgs/lmrecomp { };
    # The Wind Waker -- BlueWake, the static recompilation.
    bluewake = pkgs.callPackage ../pkgs/bluewake { };
    # The Wind Waker HD -- ZeldaWWHDRecomp's runtime and setup; the game compiles on first launch.
    wwhd = pkgs.callPackage ../pkgs/wwhd { sdl3 = sdl3s.game; };
    # Breath of the Wild -- Savage Wind; the game compiles on first launch.
    savagewind = pkgs.callPackage ../pkgs/savagewind { sdl3 = sdl3s.game; };
    # hactool with the BKTR fixes newer cumulative updates need; the recomps' first-launch extraction.
    hactool = pkgs.callPackage ../pkgs/hactool { };
    # Tears of the Kingdom -- UltraTears; the game compiles on first launch.
    ultratears = pkgs.callPackage ../pkgs/ultratears { sdl3 = sdl3s.game; };
    # Super Mario Sunshine -- sms-pc-port's source and its first-launch builder.
    sms-pc-port = pkgs.callPackage ../pkgs/sms-pc-port { };
    # Star Fox Adventures -- Foxhollow, the native port off SFA-Decomp.
    foxhollow = pkgs.callPackage ../pkgs/foxhollow { sdl3 = sdl3s.game; };
    # nixpkgs' Ryubing with the JIT cache size upstream Ryujinx shipped; see
    # the package for the crash the 1.3.3 default has.
    ryubing = pkgs.callPackage ../pkgs/ryubing { };
    # Extracts and rebuilds GameCube discs. wiimms-iso-tools can do the
    # first but rebuilds as a Wii disc, which boots into nothing.
    pyisotools = pkgs.callPackage ../pkgs/pyisotools { };
    # Not in nixpkgs, though its sibling wiimms-iso-tools is. Needed to
    # open and rebuild the Yaz0 archives GameCube games keep their data in.
    wiimms-szs-tools = pkgs.callPackage ../pkgs/wiimms-szs-tools { };
    # Only the Four Swords Adventures split-screen variants name this, so only
    # they build it -- sway, gamescope and bwrap are not the client's problem.
    splitscreen = pkgs.callPackage ../pkgs/splitscreen { };
    # Dolphin master, whose GBAs each play on their own output; FSA split only.
    dolphin-gba-audio = pkgs.callPackage ../pkgs/dolphin-gba-audio { };
    # Ship of Harkinian a release ahead of nixpkgs; see the package.
    shipwright = pkgs.callPackage ../pkgs/shipwright { };
    # nixpkgs' 2 Ship 2 Harkinian, its source fetched shallow; see the fetch.
    # It patches imgui and stormlib from its own `.src`, hence both overrides.
    _2ship2harkinian =
      let
        src = pkgs.callPackage ../pkgs/harbourmasters-src.nix { } {
          repo = "2ship2harkinian";
          tag = pkgs._2ship2harkinian.version;
          rev = "8a24047fbce8915993804e7819f4df4fa591551f";
          hash = "sha256-+8c6AolEjM7VDhlNTnMRoQMLze4DssARlHl33nJ1zM8=";
        };
      in
      (pkgs._2ship2harkinian.override { _2ship2harkinian = { inherit src; }; }).overrideAttrs {
        inherit src;
      };
    # nixpkgs' Perfect Dark port, at upstream's last code commit, on the ports' SDL.
    perfect_dark = pkgs.perfect_dark.override { sdl2-compat = sdl3s.sdl2; };
    # The relay Ship of Harkinian's co-op talks through, run locally so four
    # copies of Ocarina of Time on one sofa need no internet.
    anchor-server = pkgs.callPackage ../pkgs/anchor-server { };
    # The Xbox Series compatibility layer's Linux release; see the package.
    larp = pkgs.callPackage ../pkgs/larp { };
    # Another Xbox Series layer forked from larp: its release exe.
    darner = pkgs.callPackage ../pkgs/darner { };
    # VODKA's maintained fork, another larp descendant: its release CLI.
    vodka-continued = pkgs.callPackage ../pkgs/vodka-continued { };
    # GTA VI natively, over its own patched RADV; built on upstream's nixpkgs.
    pengvin = import ../pkgs/pengvin;
    # nixpkgs pins GE-Proton11-7, and larp's own notes have a GE-Proton 11
    # before 11-16 crashing RADV once host ray tracing starts.
    proton-ge = pkgs.proton-ge-bin.overrideAttrs (
      final: prev: {
        version = "GE-Proton11-20";
        __intentionallyOverridingVersion = true;
        passthru = prev.passthru // {
          variants = prev.passthru.variants // {
            x86_64-linux = {
              toolName = "${final.version}-x86_64";
              src = pkgs.fetchzip {
                url =
                  "https://github.com/GloriousEggroll/proton-ge-custom/releases/download/"
                  + "${final.version}/${final.version}-x86_64.tar.gz";
                hash = "sha256-uc5/ZGYB2IMo8oVQbzygurX/45JOjYEogs2dVX9Cq0c=";
              };
            };
          };
        };
      }
    );
  };
}
