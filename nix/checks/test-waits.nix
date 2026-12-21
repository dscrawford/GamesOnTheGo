# No bare `sleep` waits and no `| grep -q` under pipefail in the client or the
# shell tests: test-waits.py.
{ pkgs }:
let
  src = pkgs.lib.fileset.toSource {
    root = ../../.;
    fileset = pkgs.lib.fileset.unions [
      ../../src/client
      ../../tests/client
      ../../tests/stream
      ../../tests/stream-host
    ];
  };
in
pkgs.runCommand "check-test-waits" { nativeBuildInputs = [ pkgs.python3 ]; } ''
  cd ${src}
  python3 -I ${./test-waits.py} $(find src/client tests/client tests/stream tests/stream-host -type f \
    \( -name '*.sh' -o -name '*.bats' -o -name '*.bash' -o -path 'src/client/bin/*' \) | sort)
  touch $out
''
