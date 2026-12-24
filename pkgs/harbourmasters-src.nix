# A Harbour Masters port's source, byte for byte what nixpkgs' deepClone fetch
# makes, from a shallow one. deepClone clones every submodule's whole history
# and repacks it, only for these three files; the ports are unfree, so no
# cache holds that fetch and each device ran it at the first launch.
{ fetchFromGitHub }:
{
  owner ? "HarbourMasters",
  repo,
  tag,
  rev,
  hash,
}:
fetchFromGitHub {
  inherit
    owner
    repo
    tag
    hash
    ;
  fetchSubmodules = true;
  postFetch = ''
    cd $out
    # The branch nix-prefetch-git checks a fetch out on.
    echo fetchgit >GIT_BRANCH
    echo ${builtins.substring 0 7 rev} >GIT_COMMIT_HASH
    echo ${tag} >GIT_COMMIT_TAG
    # nixpkgs removes only the top .git, so each submodule's pointer to it stays.
    git config -f .gitmodules --get-regexp '^submodule\..*\.path$' | while read -r key path; do
      name=''${key#submodule.} name=''${name%.path}
      echo "gitdir: $(sed 's|[^/]*|..|g' <<<"$path")/.git/modules/$name" >"$path/.git"
    done
  '';
}
