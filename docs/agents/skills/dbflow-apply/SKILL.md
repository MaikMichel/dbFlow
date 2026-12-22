---
name: dbflow-apply
description: Deploy a dbFlow artifact with .dbFlow/apply.sh. Use to install an init or patch artifact from the depot into the development database, to check that a build deploys cleanly, or to resume a failed deployment.
metadata:
  dbflow-version: "4.0.0"
---

# dbflow-apply

`apply.sh` takes the artifact `<init|patch>_<version>.tar.gz` from the depot (`DEPOT_PATH`, folder `STAGE`), unpacks it and runs it against the database configured in `apply.env`. An **init** deployment builds the schemas from scratch, a **patch** deployment applies the changes on top. Building the artifact belongs to the `dbflow-build` skill; single statements to the `dbflow-exec-sql` skill.

## Guardrails

- Deploy only to the development database in the project's own `apply.env`, from the project root. Any other instance (another folder such as `../instances/test`, another `apply.env`, a `DB_TNS` or other connection variable from the environment) needs the user's explicit go-ahead first.
- `--init` with `CLEAR_SCHEMA_ON_INIT=YES` drops every object in the project's schemas. It needs the user's explicit go-ahead first, even on development.

## Steps

1. Check the target: read `apply.env` (`DB_TNS`, `DB_APP_USER`, `STAGE`, `DEPOT_PATH`, `CLEAR_SCHEMA_ON_INIT`). When the run prints `NAME, ... <- environment`, those values came from the environment; make sure they still point to development.
2. Check the artifact exists: `<DEPOT_PATH>/<STAGE>/<init|patch>_<version>.tar.gz`. When it is missing, build it first (`dbflow-build`).
3. For `--init`: when `CLEAR_SCHEMA_ON_INIT=YES`, ask the user for the go-ahead and wait for it.
4. Deploy:

   ```bash
   ./.dbFlow/apply.sh --patch --version <version>
   ./.dbFlow/apply.sh --init --version <version>
   ```

   Leave out `--stepwise`: it needs someone at the keyboard and stops in a run without a terminal.
5. Read the result: the deployment is done when the exit code is 0. The log lands in `LOG_PATH` under `<version>/success` or `<version>/failure`. A deployment stops on real errors (a failing script, hook or schema clearing); an object compiled with errors (ORA-24344) is a warning, and its errors are printed. Report the warnings too.

## When it stops

- **A missing password**: the run never reads one from stdin. Ask the user to put it in `apply.env` or the environment.
- **A failed patch**: fix the cause, then resume where it stopped with `--redolog <log of the failed run>` (and `--noextract` when the artifact is already unpacked).
- **Exit code 2 about a proxy in `SINGLE`**: a 3.3.x proxy grant is still in place. Hand it to the user, see `.dbFlow/docs/faq.md`.

## Details

`./.dbFlow/apply.sh --help`. Init, patch, redo and schema clearing: `.dbFlow/docs/deployment.md` (section "apply"). Runs without a terminal and environment variables: `.dbFlow/docs/deployment.md` (section "CI mode").
