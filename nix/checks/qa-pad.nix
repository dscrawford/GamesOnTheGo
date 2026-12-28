# `gotg qa`'s virtual pad: its script against a recorder (tests/qa), and what
# an environment's qaBootWait, qaMashButtons and qaStickHold put in its qa.json, unbuilt.
{ pkgs, packages }:
let
  inherit (pkgs) lib;
  mkEnv = import ../../src/client/env/machinery/lib.nix { inherit pkgs lib; };
  probe =
    args:
    mkEnv (
      {
        name = "env-n64-usa_qa_probe";
        emulator = pkgs.coreutils;
        bin = "true";
      }
      // args
    );
  qaJson = env: builtins.toJSON env.qa;
  expect =
    what: got: want:
    lib.assertMsg (got == want) "qa-pad: ${what} is ${got}, not ${want}";

  # Mario Party 4's qa.json held exactly this before mashButtons existed.
  ok =
    assert expect "a game with neither" (qaJson (probe { })) "null";
    assert expect "Mario Party 4 (pc)" (qaJson packages.env-gamecube-usa_mario_party_4_rev1-pc)
      ''{"bootWait":25}'';
    assert expect "a boot wait alone" (qaJson (probe {
      qaBootWait = 30;
    })) ''{"bootWait":30}'';
    assert expect "extra buttons alone" (qaJson (probe {
      qaMashButtons = [
        "b"
        "y"
      ];
    })) ''{"mashButtons":["b","y"]}'';
    assert expect "both" (qaJson (probe {
      qaBootWait = 30;
      qaMashButtons = [ "b" ];
    })) ''{"bootWait":30,"mashButtons":["b"]}'';
    assert expect "a stick hold alone" (qaJson (probe {
      qaStickHold = 0.08;
    })) ''{"stickHold":0.08}'';
    assert lib.assertMsg (
      !(builtins.tryEval (probe { qaMashButtons = [ "circle" ]; }).drvPath).success
    ) "qa-pad: an unknown qaMashButtons name evaluated";
    true;

  src = lib.fileset.toSource {
    root = ../../.;
    fileset = lib.fileset.unions [
      ../../src/client/qa/pad.py
      ../../src/client/qa/buttons.json
      ../../tests/qa
    ];
  };
in
assert ok;
pkgs.runCommand "check-qa-pad"
  {
    nativeBuildInputs = [
      (pkgs.python3.withPackages (ps: [
        ps.evdev
        ps.pytest
      ]))
    ];
  }
  ''
    cd ${src}
    python -m pytest tests/qa -q -p no:cacheprovider
    touch $out
  ''
