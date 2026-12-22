# REST mode

## What REST mode is

In **REST mode** (`CONN_MODE=REST`), `apply.sh` deploys through **rest_compile**, a PL/SQL package with an ORDS module installed in the target schema, over HTTPS instead of a SQL*Net connection. Use it where the database can be reached only through ORDS: a hosted APEX workspace (such as oracleapex.com), or a customer environment where SQL*Net is not open to you. Where SQL*Net is possible, deploy over SQL*Net.

REST mode is available for **SINGLE** projects only, never for MULTI or FLEX: rest_compile runs everything in the one schema it is installed in. `setup.sh` refuses `REST` for any other project mode.

There is no `setup.sh --install` in REST mode: you install rest_compile into the target schema by hand, once, and `apply.sh` sends every release to it.

The module itself, its endpoints, its request log and the contract a client has to follow are described in rest_compile's readme: [Client contract](https://github.com/MaikMichel/dbFlow/blob/4.0.0/scripts/setup/rest_compile/readme.md#client-contract) (also `db/_setup/rest_compile/readme.md` in your project).

## Requirements

- On the machine that runs `apply.sh`: `curl`, `jq` and `zip` (see [Requirements](setup.md#requirements)). Requests go out with `curl` as zipped payloads, and `jq` reads the answers; OAuth mode does not work without it.
- On the target: ORDS, and a schema that is REST-enabled (`ords.enable_schema`). The install script stops with an error on a schema that is not.
- For APEX applications: the schema belongs to exactly one APEX workspace (see [What a REST deployment does](#what-a-rest-deployment-does)).

## Installing rest_compile

`setup.sh --generate` copies the install script of the project's mode, plus rest_compile's `readme.md`, from `.dbFlow/scripts/setup/rest_compile/` to `db/_setup/rest_compile/`, because the upload dialog of SQL Workshop does not show the hidden `.dbFlow/` folder:

| `REST_USES_OAUTH` | Script |
|-------------------|--------|
| `TRUE` (default) | `db/_setup/rest_compile/install.sql` (OAuth mode) |
| `FALSE` | `db/_setup/rest_compile/install_no_oauth.sql` (token-only mode) |

Run that script in the target schema: in SQL Workshop > SQL Scripts > Upload and run, or from SQLcl or SQL*Plus connected as that schema. It ends by printing the lines to put into `apply.env`:

- `REST_SQL_URL` (and in OAuth mode `REST_OAUTH_TOKEN_URL`), built from the instance URL and the **ORDS alias** of the schema (`user_ords_schemas.pattern`), not from the workspace name. Run from SQLcl or SQL*Plus there is no APEX instance URL, so the script prints the placeholder `https://<ords-host>/ords/`: replace it with your ORDS base URL.
- In OAuth mode `REST_OAUTH_BASIC_B64`, the credentials of the OAuth client `DBFLOW_REST_COMPILE_API_CLIENT`.
- `REST_CLIENT_TOKEN`, the **client token**. It is printed **once**, on the first install: put it into `apply.env` (or your pipeline's secrets) right away. Only its hash is kept in the database, so it cannot be read back. Lost it? See [Rotating the client token](#rotating-the-client-token).

After updating the dbFlow submodule, or after changing `REST_USES_OAUTH`, refresh the copy:

```bash
$ .dbFlow/setup.sh --refresh-rest-setup
```

It rewrites `db/_setup/rest_compile/` from the submodule for the mode in `REST_USES_OAUTH` (from `apply.env`, or the environment, which wins) and removes the other mode's script. Commit the refreshed files. `apply.sh` warns, naming this command, when the copy is out of date (its `c_version` differs from the submodule's) or is the other mode's script; it never changes the copy itself.

To check an installation, run `.dbFlow/scripts/setup/rest_compile/test_endpoints.sh` (needs `curl`, `jq` and `unzip`) in the project: it reads the connection from `apply.env`, changes nothing on the target and exits with the number of failed tests. How to give it objects to export is in rest_compile's readme.

## OAuth mode or token-only mode

| | OAuth mode | Token-only mode |
|---|---|---|
| Install script | `install.sql` | `install_no_oauth.sql` |
| `REST_USES_OAUTH` | `TRUE` | `FALSE` |
| Every request sends | an OAuth access token (client credentials flow against `REST_OAUTH_TOKEN_URL` with `REST_OAUTH_BASIC_B64`) **and** the client token | the client token |
| Who rejects a stranger | ORDS, before rest_compile runs, and rest_compile | rest_compile |

**Use OAuth mode** wherever you can: the access token expires, ORDS checks it before any code of rest_compile runs, and each pipeline can get an OAuth client of its own (see [Secure operation](#secure-operation)). Use token-only mode only where an OAuth client cannot be set up, as on some hosted APEX instances.

To go from OAuth mode to token-only mode, run `disable_oauth_protection.sql` (in `.dbFlow/scripts/setup/rest_compile/`) in the target schema: it deletes the OAuth client `DBFLOW_REST_COMPILE_API_CLIENT`, the privilege and the role, and can be run again. Then set `REST_USES_OAUTH=FALSE` and run `setup.sh --refresh-rest-setup`. To go back to OAuth mode, run `install.sql` again: it recreates the role and the privilege and creates the OAuth client. Then set `REST_USES_OAUTH=TRUE` and the printed OAuth lines in `apply.env`. The client token stays the same in both directions.

## Configuring apply.env

`setup.sh --generate` (or `setup.sh --apply`) with connection mode `REST` asks for the ORDS base URL (e.g. `https://oracleapex.com/ords`) and the ORDS alias and builds both URLs from them. A REST `apply.env` looks like this:

```bash
CONN_MODE=REST
REST_SQL_URL=https://oracleapex.com/ords/myalias/dbflow/deploy
REST_APP_SCHEMA=MYSCHEMA
REST_WORKSPACE=MYWORKSPACE
REST_OAUTH_TOKEN_URL=https://oracleapex.com/ords/myalias/oauth/token
REST_OAUTH_BASIC_B64=...
REST_USES_OAUTH=TRUE
REST_CLIENT_TOKEN=...
APP_ID_MAP="100:12100"
```

- `REST_CLIENT_TOKEN` is **required** in both modes. A token in the environment wins over `apply.env` ([Environment overrides apply.env](deployment.md#environment-overrides-applyenv)), so in CI keep it, and `REST_OAUTH_BASIC_B64`, in the pipeline's secrets rather than in a file.
- `APP_ID_MAP` gives each APEX application its id on the target. `APP_OFFSET` does not apply in REST mode. See [APEX import targets](deployment.md#apex-import-targets).
- `REST_PROXY` and `REST_ALLOW_HTTP` are described below.

Every variable, with its default, is listed in [Configuration](configuration.md#rest). `setup.sh` writes `apply.env` with mode 600, so only you can read it; for an `apply.env` written by an older version run `chmod 600 apply.env`.

## Proxies and CDNs

- **An outgoing proxy:** set `REST_PROXY` (e.g. `http://proxy:3128`); `curl` sends every request through it.
- **A proxy or CDN in front of ORDS:** rest_compile takes its parameters as HTTP headers. Many proxies and CDNs (Akamai, nginx with its default `underscores_in_headers off`, ...) silently drop request headers whose names contain an underscore, so the parameter would arrive empty. `apply.sh` therefore sends every header in its hyphen form (`file-name`, `target-app-id`, `x-dbflow-token`). Clients of your own should do the same (see the [Client contract](https://github.com/MaikMichel/dbFlow/blob/4.0.0/scripts/setup/rest_compile/readme.md#client-contract)).
- **oracleapex.com** sits behind Akamai, which turns away requests that do not look like they come from a browser. `apply.sh` sends browser-like `user-agent`, `accept-language` and `sec-fetch-*` headers with every request for that reason.
- **Only `https://`:** `apply.sh` refuses a `REST_SQL_URL`, and in OAuth mode a `REST_OAUTH_TOKEN_URL`, that starts with `http://` (case ignored, `localhost` too) and stops before the first request, because the client token and the OAuth credentials would travel unencrypted. For a local test instance without TLS set `REST_ALLOW_HTTP=TRUE`, never for a target reached over a network you do not control. The client token and the `Authorization` header reach `curl` on its standard input, never on its command line, so they do not show up in the process list.

## What a REST deployment does

`apply.sh` runs the same steps as over SQL*Net (see [apply](deployment.md#apply)), but each file goes to rest_compile as a request:

1. **API level check.** Before anything else, `apply.sh` asks rest_compile's health check (`GET compile`) once, with the same credentials as every other request. It stops with exit 2, before it changes anything on the target and also in CI mode, when the server answers HTTP 401 or 403 (the credentials are wrong) or reports an **API level** below 4 (rest_compile on the target is too old, see [Upgrading rest_compile](#upgrading-rest_compile)). Any higher level is accepted.
2. **Files.** Each install file is expanded on the client: files pulled in with `@`/`@@` are inlined, each ending on its own as in SQL*Plus, and `define` values are substituted. The result is sent as a ZIP payload and run statement by statement in the target schema. The `PROMPT` lines of the driver files show up in the apply log, as SQL*Plus shows them over SQL*Net.
3. **Errors.** A deployment stops on the first real error, as over SQL*Net: anything rest_compile answers other than `success:true` aborts the deployment with a non-zero exit and records it as a failure. An object created with compilation errors (ORA-24344) is a warning: its problems are printed and the deployment goes on ([ADR 0004](adr/0004-stop-on-errors-not-on-compile-errors.md)).
4. **APEX applications** are imported into the workspace and schema rest_compile belongs to. `apply.sh` sends no target workspace or schema, only the target id (from `APP_ID_MAP`). A schema that belongs to several APEX workspaces cannot be used to import applications through dbFlow.
5. **Schema clearing** (`CLEAR_SCHEMA_ON_INIT=YES`, see [Schema clearing](deployment.md#schema-clearing)) works in REST mode too. It keeps rest_compile's own objects (`REST_COMPILE`, `REST_COMPILE_CONFIG`, `REST_COMPILE_LOGS`).

Every request that changes the database is written to rest_compile's **request log**, the table `rest_compile_logs`: metadata only, never the script content (see [Secure operation](#secure-operation)).

## Upgrading rest_compile

An upgrade is running the current install script again over an existing installation. There is no separate upgrade script.

1. Update the dbFlow submodule.
2. Run `.dbFlow/setup.sh --refresh-rest-setup` and commit the refreshed `db/_setup/rest_compile/`.
3. Run the refreshed install script of your mode in the target schema, on every target.
4. Optionally run `test_endpoints.sh` against it.

What an upgrade keeps and what it resets:

- The **client token** is kept: the script prints `# REST_CLIENT_TOKEN unchanged: ...` instead of a token, and the value in your `apply.env` stays valid.
- The **OAuth client** is kept, and gets its role back if it lacks it.
- The **request log** is not kept: `rest_compile_logs` is dropped and created again empty. Copy rows you need first.

## Rotating the client token

To get a new client token, because it was lost or leaked or as a routine, run in the target schema from SQL (SQL Workshop, SQLcl, SQL*Plus), with server output on:

```sql
exec rest_compile.rotate_client_token
```

It prints the new `REST_CLIENT_TOKEN="..."` line, and the old token stops working at once. Put the new one into `apply.env` or your pipeline's secrets. `rotate_client_token` cannot be called over REST.

After a rotation, the first request in a pooled ORDS session may fail once with ORA-04068 (existing state of packages has been discarded). dbFlow does not retry on its own: run the deployment again once.

When the token's package `rest_compile_config` is missing or invalid (dropped, or an installation stopped before the token was created), every request is rejected; `exec rest_compile.rotate_client_token` creates a new token.

## Secure operation

Whoever holds the credentials of an installation can run any SQL and PL/SQL in its schema over the network, with that schema's privileges. Run it like any other deployment access to production.

**A dedicated deployment schema with minimal privileges.** rest_compile runs every statement with the privileges of the schema that owns it, and imports APEX applications only into that schema and its workspace. Install it only into the application schema you deploy to, and give that schema only what the application needs: no DBA role, no `... ANY ...` system privileges, no grants on other schemas' objects it does not use. Use a schema that belongs to exactly one APEX workspace.

**Prefer OAuth mode.** See [OAuth mode or token-only mode](#oauth-mode-or-token-only-mode). In token-only mode the client token is the only protection.

**One OAuth client per pipeline.** The install script creates one OAuth client, `DBFLOW_REST_COMPILE_API_CLIENT`. Give every pipeline, and everyone who deploys by hand, a client of their own: the request log then names who called, and deleting one client cuts off one pipeline without touching the others. Create one in the target schema, with a name of your choice:

```sql
begin
  oauth.create_client(
    p_name            => 'DBFLOW_PIPELINE_PROD',
    p_grant_type      => 'client_credentials',
    p_description     => 'dbFlow pipeline prod',
    p_support_email   => 'deploy@example.com',
    p_privilege_names => 'DBFLOW_REST_COMPILE_API_PRIV');
  oauth.grant_client_role(
    p_client_name => 'DBFLOW_PIPELINE_PROD',
    p_role_name   => 'DBFLOW_REST_COMPILE_API_ROLE');
  commit;
end;
/
select client_id, client_secret from user_ords_clients where name = 'DBFLOW_PIPELINE_PROD';
```

That pipeline's `REST_OAUTH_BASIC_B64` is `<client_id>:<client_secret>` in base64 on one line (`printf '%s' '<client_id>:<client_secret>' | base64 | tr -d '\n'`). Revoke it with `exec oauth.delete_client(p_name => 'DBFLOW_PIPELINE_PROD')` followed by `commit`. The client token is one per installation and shared by all clients. `disable_oauth_protection.sql` deletes only `DBFLOW_REST_COMPILE_API_CLIENT`: delete the clients you created yourself.

**Take the module offline when you are not deploying.** The endpoints answer only while the ORDS module `com.dbflow.deploy` is published. Where deployments are rare, unpublish it after a deployment and publish it again right before the next one, in the target schema:

```sql
begin
  ords.publish_module(p_module_name => 'com.dbflow.deploy', p_status => 'NOT_PUBLISHED');  -- 'PUBLISHED' to take it online again
  commit;
end;
/
```

`apply.sh` does not do this for you. When a target is no longer deployed through REST at all, delete the module (`exec ords.delete_module(p_module_name => 'com.dbflow.deploy')`, then `commit`) and run `disable_oauth_protection.sql`. Running the install script again brings it back, with the same client token and a new OAuth client.

**Debug artefacts may contain secrets.** With `DBFLOW_DEBUG` set (`1`, `TRUE` or `YES`), `apply.sh` keeps a copy of everything it sends in `<LOG_PATH>/debug_<version>/`: the expanded SQL files with their defines substituted, the ZIP payloads and the APEX import files. They contain whatever the deployed scripts contain, such as passwords in a `create user`. `DEBUG` traces every command with its values, the client token and the access token included. Use both only for troubleshooting, not in a pipeline whose output others can read, and delete the debug folder afterwards. Projects generated by dbFlow 4.0.0 or later list `<LOG_PATH>/debug_*` in `.gitignore`; for older projects add that line yourself.

**`http://` only with `REST_ALLOW_HTTP`**, and only for a local test instance (see [Proxies and CDNs](#proxies-and-cdns)). Keep `apply.env` private (mode 600), or provide the secrets as environment variables in CI.

**What the request log records.** `rest_compile_logs` gets one row for every request to an endpoint that changes the database (`compile`, `compileschema`, `impapp`, `rmstaticfile`), also when it is rejected: time, endpoint, file name, payload size and SHA-256, result, HTTP status, OAuth client name and remote address. It never stores the script content, the payload or any credential; to check which file was deployed, compare its SHA-256. Keep in mind:

- the read-only endpoints (the health check and the exports) are not logged;
- behind a reverse proxy or load balancer the remote address is that of the proxy, so use the proxy's access log to find the caller;
- in token-only mode the OAuth client is empty, so the log cannot tell callers apart;
- the table lives in the deployment schema, so a deployment can change it too, and an upgrade recreates it empty: copy rows you need to keep (e.g. for an audit) to a place outside the schema, and clean up old rows yourself.

## Troubleshooting

| What you see | Cause | What to do |
|---|---|---|
| `apply.sh` stops at the API level check with HTTP 401 or 403 | The credentials are wrong or missing | Check `REST_CLIENT_TOKEN`, and in OAuth mode `REST_OAUTH_BASIC_B64` and `REST_OAUTH_TOKEN_URL`. A lost token: [rotate it](#rotating-the-client-token) |
| `apply.sh` stops at the API level check: `api_level` below 4 | rest_compile on the target is older than this dbFlow | [Upgrade rest_compile](#upgrading-rest_compile) |
| A warning that the copy in `db/_setup/rest_compile/` differs from the submodule | The submodule was updated, or `REST_USES_OAUTH` changed | Run `.dbFlow/setup.sh --refresh-rest-setup`, commit, and upgrade the targets |
| ORA-04068 on the first request after a rotation | ORDS still held the old package state in a pooled session | Run the deployment again once |
| Every request is rejected, also with the right token | `rest_compile_config` is missing or invalid | `exec rest_compile.rotate_client_token` in the target schema |
| `apply.sh` stops before the first request, naming `REST_ALLOW_HTTP` | A REST URL starts with `http://` | Use the `https://` URL; `REST_ALLOW_HTTP=TRUE` only for a local test instance |
| The install script ends with an error about REST | The schema is not REST-enabled | `ords.enable_schema` in the schema, then run the script again |
| An APEX import gets HTTP 400 naming a workspace | The schema belongs to several APEX workspaces | Install rest_compile into a schema that belongs to exactly one workspace |
| Parameters arrive empty on the server (e.g. no file name in the log) | A proxy or CDN drops headers with underscores | Send the hyphen form of every header (see [Proxies and CDNs](#proxies-and-cdns)) |
