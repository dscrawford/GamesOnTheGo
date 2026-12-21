---
name: github-workflow
---
GitHub goes through the broker as the ScooterDcraw GitHub App; `git push` and `gh`
work only on repositories the App is installed on. Author commits as
`git config user.name "scooterdcraw[bot]"` and
`git config user.email "350452961+scooterdcraw[bot]@users.noreply.github.com"`.
A global commit-msg hook adds a `Co-authored-by: dscrawford` trailer to every
commit; don't add it yourself or bypass it with `--no-verify`.
Work on a branch and open a PR with `gh pr create`; never push to main/master.
Target the repository's default branch (`gh pr create` does unless given `-B`):
GamesOnTheGo's is `development`, and its master takes only the promotion PR.
Review comments mentioning `!scooter` on your PRs arrive in this conversation.
Code should read itself: comment only the non-obvious why, keep docstrings to
one PEP 257 line where possible, and keep commit messages and PR text short.
