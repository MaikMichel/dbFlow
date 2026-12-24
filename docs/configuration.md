# Configuration

A **dbFlow** project is configured by two env files, written by `setup.sh` (see [Setting up a project](setup.md#setting-up-a-project)):

- `build.env` describes the project itself. It is versioned, and it is the same for every instance.
- `apply.env` describes one instance: its connection, its stage and its secrets. It is listed in `.gitignore` and is not versioned. Every instance directory has its own.

Both files hold only assignments ([Env files hold only assignments](setup.md#env-files-hold-only-assignments)). A variable in the environment wins over the same variable in `apply.env`, even when it is empty, but never over `build.env` ([Environment overrides apply.env](deployment.md#environment-overrides-applyenv)). This page lists every variable; the other pages link here instead of repeating them.

## build.env

| Variable | Meaning | Default |
|----------|---------|---------|
| `PROJECT` | Name of the project, given with `setup.sh --generate <name>` | the name given |
| `PROJECT_MODE` | Project mode: `SINGLE`, `MULTI` or `FLEX` (see [Project modes](concept.md#project-types)) | `MULTI` in the wizard |
| `APP_SCHEMA` | The application schema. In SINGLE the only schema, the label of the folder under `db/` | SINGLE: `<project>`, MULTI: `<project>_app` |
| `DATA_SCHEMA` | MULTI only: the data schema | `<project>_data` |
| `LOGIC_SCHEMA` | MULTI only: the logic schema | `<project>_logic` |
| `WORKSPACE` | The APEX workspace the applications belong to. Not written in FLEX, where the folder below `apex/` names the workspace | `<project>` |
| `BUILD_BRANCH` | Branch `release.sh --build` builds the release tests (nightly builds) on | `build` in the wizard |
| `CHANGELOG_SCHEMA` | Schema that runs `reports/changelog/template.sql` on apply (see [Generating Changelogs](features.md#generating-changelogs)) | SINGLE: `<project>`, MULTI/FLEX: `<project>_app` |
| `INTENT_PREFIXES` | Array of commit message prefixes the changelog groups by | `( Feat Fix )` |
| `INTENT_NAMES` | Array of headings, one for each prefix | `( Features Fixes )` |
| `INTENT_ELSE` | Heading for commits without a known prefix | `"Others"` |
| `TICKET_MATCH` | Regular expression that finds a ticket key in a commit message | `"[A-Z]\+-[0-9]\+"` |
| `TICKET_URL` | URL the ticket key is appended to | a placeholder URL |
| `RELEASENOTES_SCHEMA` | MULTI and FLEX: schema that runs `reports/release_notes/template.sql` (see [Generating Release Notes](features.md#generating-release-notes)) | none |
| `REMIND_ME` | A reminder `apply.sh` shows before it deploys, asking to proceed; in CI mode it is printed as a warning | `""` (none) |
| `EXCLUDE_SCAN_DB_PATHES` | Array of folders below a schema folder that `build.sh` does not scan, such as `( tests/packages )` (see [Excluding paths](deployment.md#excluding-paths)) | none |
| `EXCLUDE_EXEC_DB_PATHES` | Array of folders below a schema folder whose files `apply.sh` does not run (see [Excluding paths](deployment.md#excluding-paths)) | none |

`build.env` is part of the artifact: `apply.sh` loads the `build.env` of the release it deploys.

## apply.env

### Every connection mode

| Variable | Meaning | Default |
|----------|---------|---------|
| `CONN_MODE` | Connection mode: `SQLNET` or `REST` (see [REST mode](rest-mode.md); `REST` needs a SINGLE project) | `SQLNET` |
| `DEPOT_PATH` | Path to the depot the artifacts are written to and read from (see [Depot](concept.md#depot)) | `_depot` in the wizard |
| `STAGE` | Stage of this instance, the branch whose artifacts it deploys (`develop`, `test`, `master`, ...) | `develop` in the wizard |
| `SQLCLI` | The SQL client that runs the scripts: `sqlplus` or `sql` (SQLcl) | `sqlplus` in the wizard |
| `LOG_PATH` | Path the logs and the installed files of each deployment are kept in, below the version and `success` or `failure` | `_logs` |
| `CLEAR_SCHEMA_ON_INIT` | `YES` (uppercase) clears the schemas at the start of an init deployment (see [Schema clearing](deployment.md#schema-clearing)); anything else keeps them | `NO` |
| `APP_ID_MAP` | Exact target ids of the APEX applications, `source:target[,source:target]`, such as `"1111:12120"`. When set, `APP_OFFSET` is ignored (see [APEX import targets](deployment.md#apex-import-targets)) | none |
| `APP_OFFSET` | SQLNET only, without `APP_ID_MAP`: number added to every APEX application id on import | `0` |
| `TEAMS_WEBHOOK_URL` | Microsoft Teams webhook that gets a message after a deployment (see [MS Teams Notification](features.md#ms-teams-notification)) | none |
| `VAR_LIST` | Variables handed to the global hook scripts, separated by colons, such as `"STAGE:DEPOT_PATH"` (see [Usage of environment variables](features.md#usage-of-environment-variables)) | none |

### SQLNET

| Variable | Meaning | Default |
|----------|---------|---------|
| `DB_TNS` | Connection `host:port/service` | `localhost:1521/freepdb1` in the wizard |
| `DB_APP_USER` | Deployment user. SINGLE: the schema itself, dbFlow always connects as this user. MULTI and FLEX: the proxy user that connects through to each schema (`<project>_depl` in the wizard) | none |
| `DB_APP_PWD` | Password of `DB_APP_USER`, written as a stored password (base64 behind a leading `!`, not encryption). Empty: asked for, or in CI mode the run stops | none |
| `DB_ADMIN_USER` | Admin user for `setup.sh --install` and the scripts in `db/_setup` (`sys`, `admin`, ...) | `sys` in the wizard |
| `DB_ADMIN_PWD` | Password of `DB_ADMIN_USER`, a stored password like `DB_APP_PWD` | none |
| `APEX_WORKSPACE` | Overrides the APEX workspace of the import (`WORKSPACE` from `build.env`, or the FLEX folder) on this instance (see [APEX import targets](deployment.md#apex-import-targets)) | none |

### REST

See [REST mode](rest-mode.md) for how these work together.

| Variable | Meaning | Default |
|----------|---------|---------|
| `REST_SQL_URL` | URL of rest_compile: `https://<ords-host>/ords/<alias>/dbflow/deploy`, where `<alias>` is the ORDS alias the install script prints | none, required |
| `REST_CLIENT_TOKEN` | The client token, printed once by the rest_compile install script. Required in OAuth mode and in token-only mode | none, required |
| `REST_USES_OAUTH` | `TRUE` for OAuth mode (`install.sql`), `FALSE` for token-only mode (`install_no_oauth.sql`) | `TRUE` |
| `REST_OAUTH_TOKEN_URL` | OAuth mode: `https://<ords-host>/ords/<alias>/oauth/token` | none |
| `REST_OAUTH_BASIC_B64` | OAuth mode: `client_id:client_secret` of the OAuth client in base64 | none |
| `REST_APP_SCHEMA` | The schema rest_compile is installed in, which is also the APEX parsing schema | none, required |
| `REST_WORKSPACE` | The APEX workspace of `REST_APP_SCHEMA` | none, required |
| `REST_PROXY` | Proxy `curl` sends the requests through, such as `http://proxy:3128` | none |
| `REST_ALLOW_HTTP` | `TRUE` allows `http://` REST URLs, for a local test instance without TLS only | `FALSE` |

### Your own variables

Variables you add yourself, for example the ones `VAR_LIST` hands to the hooks, are kept when `setup.sh --apply` writes the file again (see [Running it again](setup.md#running-it-again)).

## Environment only

These are read from the environment, not from the env files:

| Variable | Meaning |
|----------|---------|
| `DBFLOW_JENKINS` | Any value switches on [CI mode](deployment.md#ci-mode), even with a terminal, and skips pushing the artifact to a depot repository |
| `DBFLOW_<schema>_PWD` | MULTI and FLEX (and SINGLE without `DB_APP_USER`): password of a schema, dbFlow then connects directly as that schema instead of by proxy. The schema is the folder name without a number prefix: `db/1_hr` uses `DBFLOW_hr_PWD` |
| `wiz_*` | The answers of `setup.sh --generate <name> --wizard` (see [Without wizard](setup.md#without-wizard)) |
| `DBFLOW_DEBUG` | `1`, `TRUE` or `YES`: `apply.sh` keeps a copy of everything it sends in REST mode in `<LOG_PATH>/debug_<version>/`. The copies may contain secrets |
| `DEBUG` | `1`, `yes` or `true` (also in `build.env`): every command is traced with its values, secrets included |
