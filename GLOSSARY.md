# dbFlow

dbFlow builds and deploys Oracle/APEX projects from a git repository, consumed as a git submodule (`.dbFlow/`) by those projects.

## Projects

**Project mode**:
How a project's schema folders under `db/` relate to database schemas: SINGLE has one schema, `DB_APP_USER`, and its folder name is only a label; MULTI has the fixed data/logic/app schemas and FLEX any number of them, where each folder name is a schema reached through `DB_APP_USER` by proxy.
_Avoid_: schema mode, project type

**Env file**:
`build.env` or `apply.env`, a file that only assigns values to variables: blank lines, comments, `NAME=value` and one-line `NAME=( … )` arrays, where values may refer to variables but run no commands. dbFlow stops when an env file holds anything else (ADR 0008).
_Avoid_: config script, settings file

## Deployments

**Init deployment**:
A deployment that builds a release's schemas from scratch, on empty or cleared schemas. On a production instance it runs once, for the first release; on a build or test instance it lays down a known release that patches are then tested against.
_Avoid_: initial install, full deployment, fresh install

**Patch deployment**:
A deployment of the changes between two releases, applied on top of the previous release already in the schemas. Every deployment to production after the first is a patch deployment.
_Avoid_: update, delta deployment, upgrade

**Schema clearing**:
Dropping every object in the project's schemas at the start of an init deployment. It happens only when `CLEAR_SCHEMA_ON_INIT=YES`, and a failed schema clearing stops the deployment.
_Avoid_: drop all, schema reset, wipe

## REST deployment

**REST mode**:
The connection mode where dbFlow deploys through the rest_compile ORDS module over HTTPS instead of a SQL*Net connection. Only available for SINGLE projects.
_Avoid_: REST connection, ORDS mode

**OAuth mode**:
A REST mode installation where every request needs an OAuth bearer token (client credentials) and the client token.
_Avoid_: secured mode

**Token-only mode**:
A REST mode installation where the client token is the only credential; meant for hosted APEX where OAuth set-up is impractical.
_Avoid_: no-OAuth mode, insecure mode

**Client token**:
The random secret, created when rest_compile is installed, that every REST request must present in both OAuth mode and token-only mode. It is not derived from schema or workspace names.
_Avoid_: dbflow token, API key

**ORDS alias**:
The URL mapping pattern of the schema rest_compile is installed in (`user_ords_schemas.pattern`), by default the lowercased schema name. It is the path segment after the ORDS base URL in `REST_SQL_URL` and `REST_OAUTH_TOKEN_URL` (`https://host/ords/<alias>/dbflow/deploy`); it is not the workspace name.
_Avoid_: schema alias, workspace path, URL prefix

**API level**:
The single number the health check of a rest_compile installation reports as its contract with clients. It only ever goes up. A client states the minimum it needs and accepts any higher level; a breaking change raises that minimum. It is separate from the package version, which names the dbFlow release that last changed rest_compile.
_Avoid_: API version, protocol version

**Upgrade**:
Running the current rest_compile installer again over an existing installation. There is no separate upgrade script: the installer must be safe to re-run, and keeps the client token and the OAuth client. The request log is not kept.
_Avoid_: reinstall, migration

**Request log**:
The table `rest_compile_logs`: one row per call of a rest_compile endpoint that changes the database (`compile`, `compileschema`, `impapp`, `rmstaticfile`), rejected calls included. It holds metadata only (time, endpoint, file name, payload size and SHA-256, result, HTTP status, OAuth client, remote address), never the script content or the payload.
_Avoid_: deployment log, audit log, payload log

**Rejection**:
A rest_compile answer that refuses a request before anything is run: HTTP 400 for invalid input (an `enable-warnings` value, an `impapp` target) or 401 for a wrong or missing client token, with the body `{success:false, error:<reason phrase>, status, message}`. An error while running a script or a compile is no rejection: it comes back as JSON with HTTP 200 (ADR 0004).
_Avoid_: validation error, bad request error

## Running unattended

**CI mode**:
A run in which no one is at the keyboard, switched on by `DBFLOW_JENKINS` or by the absence of a terminal. In CI mode a script never waits for input: each question either takes its default or stops the run with an error. Two deliberate exceptions, decided in #52, answer their question with yes instead: an existing release tag on another commit is moved to the target branch, and `apply.sh --init` goes on without its confirm question (clearing the schemas still needs `CLEAR_SCHEMA_ON_INIT=YES`).
_Avoid_: Jenkins mode, batch mode, non-interactive mode

**Environment override**:
A variable that exists in the environment when a script starts and therefore wins over the same variable in `apply.env`, even when it is empty (ADR 0002). Values from `build.env` are never environment overrides. Each run names its environment overrides (`DB_TNS <- environment`), and a run never writes their values back to `apply.env`. Generating `apply.env` with `setup.sh` is not a run: there an environment override is the default for its variable and is written to the new file, except a secret (a password or the client token), which is never written.
_Avoid_: env var override, external value, CI variable

**Stored password**:
A password kept in `apply.env`, written base64 encoded behind a leading `!` so that it is not readable at a glance; this is not encryption. dbFlow writes a password it reads in plain text back in this form, unless it came from the environment.
_Avoid_: encrypted password, saved password, obfuscated password

## Coding agents

**Agent skill**:
A skill that dbFlow installs into a project so that coding agents call `exec-sql.sh`, `build.sh` (with `release.sh`) or `apply.sh` the way dbFlow intends. It is a copy from the submodule, refreshed by running `setup.sh --agents` again.
_Avoid_: agent snippet, AGENTS block

**Routing block**:
The short, dbFlow-managed block in a project's `AGENTS.md` or `CLAUDE.md` that tells coding agents which agent skill to use for which task. It holds no instructions of its own.
_Avoid_: managed block, agent instructions

## Testing dbFlow

**Test case**:
One run of the Docker test harness for one combination of project mode, connection mode, REST auth variant (where it applies) and SQL client. It generates its own project with its own schemas and workspace, and goes through the same sequence of deployments as every other test case.
_Avoid_: cell, matrix job, scenario

**Fixture**:
One version (v1 or v2) of the project content that every test case deploys, written once for the data, logic and app parts of a project and turned into each project mode's layout. Each version is a complete snapshot, so a file missing from v2 counts as deleted. It comes with the checks that prove the deployment worked.
_Avoid_: test data, sample project

**Hosted run**:
A manual run of the REST test steps against a REST mode installation that dbFlow does not control, such as oracleapex.com, with only the privileges an ordinary workspace schema has. It is never part of the full matrix.
_Avoid_: oracleapex test, manual matrix

**Smoke run**:
A run of only the test cases marked for it (by default one per connection mode), wherever it runs. Every smoke run runs the same test cases; only the platform dbFlow runs on changes. In CI it gives quick feedback on a push to `develop` and is not a release gate; on macOS it is a manual release step.
_Avoid_: quick test, sanity run, macOS run

**Full matrix**:
A run of every test case. It is a release gate: the release PR cannot merge until it is green.
_Avoid_: full run, all tests

## Releasing dbFlow

**Release PR**:
The pull request from `develop` into `master` whose merge, as a merge commit, is the release. The release gates run on it and the sign-offs are recorded on it.
_Avoid_: release branch, merge PR

**Release checklist**:
The ordered steps of every release, copied from the template into the release PR, whose ticked items link to the release gates and sign-offs. Every release goes through the same checklist; steps needed only once for one release are kept outside it.
_Avoid_: release template, runbook

**Sign-off**:
The record on the release PR that a manual release step passed on a given commit, or was waived for a failure on the hosted instance's side, with the reason given. A missing sign-off blocks the release just like a red full matrix.
_Avoid_: approval, manual check
