<!--
Release checklist (see GLOSSARY.md): the same steps for every release.
Open this release PR with
  gh pr create --base master --head develop --template release.md --title "Release <version>"
and replace every <version> below. Steps needed only for one release live on
that release's tracking issue, not here.
-->

# Release `<version>`

## Before opening this PR (on `develop`)

- [ ] `CHANGELOG.md` heading `## [<version> - <planned date>]` with the entries written. This heading *is* dbFlow's version (`apply.sh` compares it between build and apply).
- [ ] Only if `scripts/setup/rest_compile/` changed since the last tag: `c_version` in `rest_compile.pks` set to `<version>`, the API level (`c_api_level`) raised if the client contract changed, install scripts regenerated (`drift-check` catches a missed regeneration). Otherwise skip this step.
- [ ] A full matrix green on the current `develop` head (nightly or `workflow_dispatch`): link to the run.

## On this PR

1. [ ] `harness`, `drift-check` and `docs` green on the PR head.
2. [ ] Sign-off for the Hosted run (`tests/manual/hosted-rest.sh`) on the head SHA: link to the comment.
3. [ ] Sign-off for the smoke run on macOS (`tests/run.sh --host --smoke`) on the head SHA: link to the comment.
4. The sign-off rule: a commit that only touches `CHANGELOG.md` or `docs/` keeps the sign-offs; any other commit means doing 2 and 3 again. A sign-off may waive a Hosted run failure caused by the instance itself (reason written down), never one caused by dbFlow; the smoke run on macOS can't be waived. A missing or failed sign-off blocks the merge.
5. [ ] CHANGELOG date still right; if it slipped, corrected with a CHANGELOG-only commit.
6. [ ] Merged with a **merge commit** (never squash).

A sign-off is one comment per manual step on this PR, with the printed summary, SHA, date and environment.

## After the merge

7. [ ] Annotated tag `<version>` on the merge commit, pushed. Tags are never moved; no floating tags.
8. [ ] GitHub Release "Release `<version>`", marked latest. Notes: the CHANGELOG section; for a major release, a link to "Upgrading to `<version>`".
9. [ ] `docs.yml` deployed: the `gh-pages` commit names the tag's commit.
10. [ ] `git push origin master:develop`.

---

The docs go live by publishing the release; between releases, run `docs.yml` by hand (`workflow_dispatch`) from `master`.
