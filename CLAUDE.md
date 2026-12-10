# dbFlow: maintainer instructions

This file is for agents working **on dbFlow itself** (this repo). dbFlow is consumed as a git submodule (`.dbFlow/`) inside user projects. Guidance for agents working *in those projects* lives in `docs/agents/*.md` (e.g. `exec-sql.md`), which `setup.sh --agents` injects into the parent project's `AGENTS.md`. Keep that folder user-facing; maintainer-only AI material (skill config, agent docs) goes in `.agents/`.

`AGENTS.md` is a symlink to this file.

## Agent skills

### Issue tracker

Issues live in GitHub Issues on `MaikMichel/dbFlow` (public), driven via the `gh` CLI. See `.agents/issue-tracker.md`.

### Triage labels

The five default triage roles, each label named after its role (`needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`). See `.agents/triage-labels.md`.

### Domain docs

Single-context: one `GLOSSARY.md` and `docs/adr/` at the repo root (created lazily). See `.agents/domain.md`.
