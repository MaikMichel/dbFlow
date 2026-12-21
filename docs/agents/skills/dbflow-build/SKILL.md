---
name: dbflow-build
description: Build a dbFlow artifact with .dbFlow/build.sh, or make a release with .dbFlow/release.sh. Use to check which files a patch would contain, build an init or patch artifact for a version, or merge branches and build a release.
metadata:
  dbflow-version: "4.0.0"
---

# dbflow-build

`build.sh` turns the state of the git repository into an artifact in the depot (`DEPOT_PATH`): an **init** artifact holds the whole product, a **patch** artifact the files changed between two commits. `release.sh` merges a source branch into a target branch, builds the patch there and tags the version. Deploying an artifact belongs to the `dbflow-apply` skill.

## Guardrails

- `build.sh` and `build.sh --listfiles` are free to run.
- `release.sh` runs only after the user's explicit go-ahead for this specific run, naming source branch, target branch and version. It merges, commits and tags in git, and may push.
- The version always comes from the user. Ask for it; never pick or calculate one yourself, `major`, `minor` and `patch` included.

## Steps: build

1. See what goes in. For a patch, list the files first:

   ```bash
   ./.dbFlow/build.sh --patch --version <version> --listfiles [--start <hash|tag>] [--end <hash|tag>]
   ```

   `--start` defaults to `ORIG_HEAD`, `--end` to `HEAD`. Check that the list matches the change you expect; when it doesn't, pick start and end with the user.
2. Build:

   ```bash
   ./.dbFlow/build.sh --init --version <version>
   ./.dbFlow/build.sh --patch --version <version> [--start <hash|tag>] [--end <hash|tag>]
   ```

   `--apply` deploys right after the build, so the `dbflow-apply` guardrails hold for it.
3. Read the result: the build is done when the exit code is 0 and the depot holds `<init|patch>_<version>.tar.gz` under the current branch's folder. The log names the files it took and every error.

When the depot is a git repository with a remote, `build.sh` commits and pushes the artifact; only `DBFLOW_JENKINS` skips that. Tell the user before a build in such a project.

## Steps: release

1. Show what the release would take, and change nothing yet:

   ```bash
   ./.dbFlow/list.sh --target_branch <target>
   ```

2. Ask the user for the go-ahead, naming source, target and version, e.g. "release `develop` into `test` as `1.4.0`?". Wait for the answer.
3. Run exactly what was agreed:

   ```bash
   ./.dbFlow/release.sh --source <source> --target <target> --version <version>
   ```

   Add `--gate`, `--build` or `--apply <folder>` only when the user asked for them. `--apply` deploys, so the `dbflow-apply` guardrails hold for its folder.
4. Read the result: done when the exit code is 0, the target branch holds the merge and the version tag exists. `release.log` in the project root has the whole run.

## Details

`./.dbFlow/build.sh --help`, `./.dbFlow/release.sh --help`. Folder order, `--keepfolder`, `--transferall`, `--forceddl` and the release options: `.dbFlow/docs/deployment.md` (sections "build" and "release"). Depot and branches: `.dbFlow/docs/concept.md`.
