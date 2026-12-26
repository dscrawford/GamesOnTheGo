# nixpkgs' deepClone fetch of a Harbour Masters port, made shallow with the same bytes:
# they are unfree, so no cache holds it, and each device cloned every submodule's history.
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
      # Starship lists tools/asm-differ, which its tree does not check out.
      [ -d "$path" ] || continue
      echo "gitdir: $(sed 's|[^/]*|..|g' <<<"$path")/.git/modules/$name" >"$path/.git"
    done
  '';
}
