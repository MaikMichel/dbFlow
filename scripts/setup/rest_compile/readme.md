# dbFlow REST Compile

## What `rest_compile` is

`rest_compile` is a lightweight deployment component for Oracle environments where direct database access is not available or not desired. It installs a PL/SQL package, a small log table, and an ORDS REST module that together allow dbFlow to send SQL or PL/SQL deployment payloads over HTTPS instead of using SQL*Net.

In practice, `rest_compile` acts as a remote execution endpoint for deployment artifacts. A client such as dbFlow can upload a script to the REST service, and the package executes the contained statements inside the target schema.

## What it is used for

`rest_compile` is intended for restricted environments such as:

- Oracle APEX workspaces
- ORDS-based environments with web access but without direct database connectivity
- customer environments where opening SQL*Net access is not possible or not approved

This makes it possible to deploy selected database changes through a controlled REST interface. It is especially useful for setup, patching, and object compilation scenarios in environments that can only be reached through ORDS.

## What the installation provides

The accompanying `install.sql` installs the following pieces:

- the `rest_compile` PL/SQL package, which parses and executes incoming deployment content
- the `rest_compile_logs` table, which records the metadata of every mutating request, see [Request log](#request-log)
- an ORDS module under `/dbflow/deploy/`
- REST handlers for script execution and APEX application import
- ORDS role and privilege definitions required to secure the endpoint (the privilege `DBFLOW_REST_COMPILE_API_PRIV` is bound to the module `com.dbflow.deploy` and to the pattern `/dbflow/deploy/*`)

## How it works

For script deployment, dbFlow sends a file payload to the ORDS endpoint. `rest_compile` accepts plain text content and also supports ZIP payloads that contain exactly one file. The payload is normalized, split into executable statements, and then executed sequentially in the target schema.

The service returns a JSON response with execution status, statement counters, runtime information, and error details where available. This gives calling tools a machine-readable result that can be used for deployment feedback and troubleshooting.

The `statement_preview` of a log entry hides credentials: case ignored, the word after `identified by` and the value after `password`, `pwd`, `secret` or `token` followed by `=` or `=>` (quoted or not) are replaced with `***`. The match also hits longer names such as `p_password =>` or `client_secret =`, so a preview may hide more than a credential.

## Endpoints

All endpoints live under the module base path `/dbflow/deploy/`. Every endpoint checks the client token (see [Client token](#client-token)); with OAuth (`install.sql`) all of them are also protected by the same OAuth privilege:

| Method | Path | Purpose | Response |
|--------|------|---------|----------|
| GET  | `compile` | health check, returns `version` and `api_level` | JSON |
| POST | `compile` | execute a SQL/PLSQL payload (plain or ZIP) | JSON |
| POST | `impapp` | import an APEX application into the module's own workspace and schema (see [Import target](#client-contract)) | JSON |
| POST | `compileschema` | recompile all/invalid objects of the schema | JSON |
| POST | `expapp` | export an APEX application (split files) | ZIP |
| POST | `expplugin` | export an APEX plugin component | ZIP |
| POST | `expstatics` | export APEX application static files | ZIP |
| POST | `exppluginfiles` | export APEX plugin files | ZIP |
| POST | `rmstaticfile` | remove an APEX static file | JSON |
| POST | `expschema` | export schema/object DDL via dbms_metadata | ZIP |
| POST | `exprest` | export an ORDS REST module | ZIP |

Export endpoints respond with `Content-Type: application/zip` on success and with the regular JSON error structure (`success: false`, `code`, `message`, `stackTrace`) on failure, so clients discriminate on the response content type.

### Request headers

Endpoint parameters are passed as HTTP request headers. Since version 1.3.0 every parameter is accepted under two names: a **hyphen form** (`app-id`, `file-name`, `export-options`, `plugin-name`, `file-ext`, `folder`, `grants-with-object`, `module-name`, `compile-all`, `db-folder`, `enable-warnings`, `warning-string`, `warning-excludes`, `target-app-id`, `target-schema`, `target-workspace`) and the legacy **underscore form** (`app_id`, `file_name`, ...).

Clients should always send the hyphen form: reverse proxies and CDNs in front of ORDS (Akamai, nginx with its default `underscores_in_headers off`, ...) silently drop request headers whose names contain underscores, which makes the parameter arrive as `NULL` on the server. The underscore form is kept only for older clients on installations that are reached without such a proxy.

## Request log

Every call of an endpoint that changes the database (`compile`, `compileschema`, `impapp`, `rmstaticfile`) writes one row to `rest_compile_logs`, also when the request is rejected (wrong client token: 401) or fails. The row is written in an autonomous transaction, so it survives a rollback or a failing request.

| Column | Content |
|--------|---------|
| `rcl_time` | time of the request (`timestamp with time zone`) |
| `rcl_endpoint` | the endpoint, e.g. `compile` |
| `rcl_file_name` | the `file-name` header (`compile`) or the file to remove (`rmstaticfile`) |
| `rcl_payload_size` | size of the request body in bytes (0 for an empty `compile` body), null for endpoints without a body |
| `rcl_payload_sha256` | SHA-256 of the request body (hex), null for endpoints without a body |
| `rcl_result` | `SUCCESS` or `ERROR` (the `success` flag of the JSON response) |
| `rcl_http_status` | HTTP status of the response; errors in the JSON response are sent with 200 |
| `rcl_client` | the name of the OAuth client (ORDS gives its `client_id` as `:current_user`, which is looked up in `user_ords_clients`), null in token-only mode |
| `rcl_remote_ip` | the remote address as ORDS sees it (`REMOTE_ADDR`) |

The script content and the payload are never stored: to check which file was deployed, compare its SHA-256 (`shasum -a 256 <file>` for a plain payload). The read-only endpoints (`GET compile` and the exports) are not logged. Old rows are not cleaned up automatically.

## Versioning and upgrades

`GET /dbflow/deploy/compile` returns the installed package `version` and an `api_level`. The `api_level` is the contract with clients, see [Client contract](#client-contract). The `version` (`c_version` in `rest_compile.pks`) is only informational: it names the dbFlow release that last changed rest_compile (4.0.0 for `api_level` 4).

Upgrading means updating the dbFlow submodule first and then re-running the install script of your mode (`install.sql` or `install_no_oauth.sql`) in the target schema (all objects are created with `create or replace`, the ORDS module definition is re-applied). Every script of both install scripts is safe to re-run: the role and the OAuth client are created only when missing, and the client gets the role back whenever it lacks it. The client token and the OAuth client are kept. An upgrade clears the request log on purpose: re-running the install script drops and recreates the `rest_compile_logs` table (on 19c, 21c and 23ai alike), so previously logged requests are lost. Export them first if you need them.

To switch from token only mode back to OAuth mode, run `install.sql` again after `disable_oauth_protection.sql` (or after `install_no_oauth.sql`): it recreates the role and the privilege, and creates the OAuth client or grants the role to the existing one. Then set `REST_USES_OAUTH=TRUE` and the printed OAuth lines in `apply.env`.

In a dbFlow project the script to upload lives in `db/_setup/rest_compile/`, a copy that `setup.sh` takes from `.dbFlow/scripts/setup/rest_compile/` (the SQL Workshop upload dialog does not show the hidden `.dbFlow/` folder). `setup.sh --generate` copies only the script of the project's mode, plus this readme. After a submodule update, or after changing `REST_USES_OAUTH`, refresh the copy with:

```bash
.dbFlow/setup.sh --refresh-rest-setup
```

It rewrites `db/_setup/rest_compile/` from the submodule for the mode in `REST_USES_OAUTH` (from `apply.env`, or the environment, which wins) and removes the other mode's script. In REST mode `apply.sh` warns, naming this command, when the copy's `c_version` differs from the submodule's or the copy is the other mode's script. It never rewrites the copy itself, so commit the refreshed files yourself.

## Client contract

Clients (dbFlow's `apply.sh`, dbFlux) implement against this section.

**API level.** `GET compile` reports one `api_level`. It only ever goes up. A client states the minimum level it needs and accepts any higher level; there is no maximum and no exact match. A breaking change raises the clients' minimum. An installation that reports no `api_level` (older than 1.1.0) counts as level 0.

**Current minimum: 4.** dbFlow 4.0.0 and the dbFlux versions built for it need `api_level` 4 or higher for every REST call, plain file compile included; there is no backward compatibility with level 3. A client checks the level once, with `GET compile`, before its first other request. `apply.sh` stops a REST deployment before it changes anything, with a non-zero exit and an upgrade hint, in CI mode too.

**Credentials.** `GET compile` needs the same credentials as every other endpoint:

| Mode | `REST_USES_OAUTH` | Install script | Every request sends |
|------|-------------------|----------------|---------------------|
| OAuth | `TRUE` (default) | `install.sql` | `Authorization: Bearer <access token>` (client credentials flow against `REST_OAUTH_TOKEN_URL` with `REST_OAUTH_BASIC_B64`) and `x-dbflow-token: <client token>` |
| Token only | `FALSE` | `install_no_oauth.sql` | `x-dbflow-token: <client token>` |

To switch an OAuth install to token only, run `disable_oauth_protection.sql`: it deletes the OAuth client `DBFLOW_REST_COMPILE_API_CLIENT`, the privilege and the role. It can be run again without error.

The client token (`REST_CLIENT_TOKEN`) is the secret the install script prints; it is mandatory in both modes. Environment variables override `apply.env`. How the token is created, kept and rotated: see [Client token](#client-token).

**Transport.** Clients send the credentials only over `https://`. `apply.sh` refuses a `REST_SQL_URL`, and with OAuth a `REST_OAUTH_TOKEN_URL`, that starts with `http://` (case ignored, `localhost` too) and stops before the first request, unless `REST_ALLOW_HTTP=TRUE`. It hands the `Authorization` and `x-dbflow-token` headers to `curl` on its standard input (`--config -`), never on its command line, so they do not show up in the process list. `test_endpoints.sh` does the same with the headers, but does not check the URL scheme.

**Header names.** The client token goes in `x-dbflow-token`. Parameters go in the hyphen form of their header (see [Request headers](#request-headers)); `apply.sh` sends `file-name` (`compile`) and `target-app-id` (`impapp`). `enable-warnings` (`compileschema`) carries only a `dbms_warning` setting value without quotes, such as `ENABLE:ALL,DISABLE:(5050,6009)`, never a whole `alter session` statement. The value must be, as a whole, a comma-separated list of `(ENABLE|DISABLE|ERROR):(ALL|SEVERE|PERFORMANCE|INFORMATIONAL|<number>|(<number>,...))` entries (case ignored) without blanks inside; blanks before and after it are ignored. Any other value, and a value of that form that `dbms_warning` refuses (such as an unknown warning number), gets HTTP 400 with a JSON message naming the expected format, and nothing is compiled. An empty or missing header leaves the warning setting as it is. The server applies the value with `dbms_warning` for this compile only and restores the session's previous setting afterwards, on errors too. The PL/SQL objects it compiles (the invalid ones, all of them with `compile-all`) get this warning setting and keep their other compiler settings, such as `PLSQL_CCFLAGS`.

**Import target.** `impapp` always imports into the module's own workspace and schema: the schema that owns `rest_compile` and the APEX workspace it belongs to. Clients do not send `target_workspace` / `target-workspace` or `target_schema` / `target-schema`; `apply.sh` sends neither. A request that still sends one is accepted when the value matches (case ignored), so older clients that send the right target keep working. A value that differs is answered with HTTP 400, `success:false` and a `message` naming the expected workspace or schema, and nothing is imported. Only when the schema belongs to several workspaces does `target-workspace` choose one of them; without it the request is answered with 400. `apply.sh` never sends it, so dbFlow imports no apps through a schema that belongs to several workspaces: install rest_compile into a schema that belongs to exactly one, rather than letting the server guess the workspace.

**Rejected requests.** A request rejected before anything runs (HTTP 400 for invalid input, HTTP 401 for a wrong or missing client token) always has the same JSON body: `success:false`, `error` with the reason phrase (`"Bad Request"`, `"Unauthorized"`), `status` with the HTTP status and a `message`. Errors while running a script or a compile are no rejections: they come with HTTP 200 and `success:false` (docs/adr/0004).

**Reading the answer of `GET compile`.**

| Answer | Meaning | Client action |
|--------|---------|---------------|
| HTTP 401 or 403 (a JSON `"error":"Unauthorized"`, an ORDS or proxy page) | the credentials are wrong or missing | stop, ask to check the client token (and in OAuth mode the OAuth client) |
| HTTP 200, `success:true`, `api_level` below the client's minimum | the installation is too old | stop, ask to update the dbFlow submodule and re-run the install script (an upgrade) |
| HTTP 200, `success:true`, `api_level` at or above the minimum | ready | go on |
| anything else | the endpoint is not reachable or not rest_compile | stop and show the answer |

## Install output: the `apply.env` lines

Both `install.sql` and `install_no_oauth.sql` end by printing the lines to put into `apply.env`. The URLs are built as `<instance url><ords alias>/dbflow/deploy` and `<instance url><ords alias>/oauth/token`:

- The ORDS alias is the schema's URL mapping pattern (`user_ords_schemas.pattern`), not the workspace name. The schema must be REST-enabled; otherwise the script ends with an error instead of printing URLs.
- The instance URL comes from APEX (`apex_mail.get_instance_url`) when the script runs in SQL Workshop. Run from SQLcl or SQL*Plus there is no APEX instance, so the script prints the placeholder `https://<ords-host>/ords/` with a comment line: replace it with your ORDS base URL.
- The OAuth client's support email is the APEX user when that is an email address. Run outside APEX, or when the APEX user is not an email address, the script builds `<user>@<workspace>.invalid` instead (lowercased, `_` in the workspace replaced by `-`), as ORDS requires an email address there.

## Client token

Every request must send the client token in the `x-dbflow-token` header, with OAuth (`install.sql`) and without (`install_no_oauth.sql`) alike. Requests without it or with a wrong one are answered with `401 Unauthorized` (docs/adr/0001).

- The token is a random secret created on the first install. Only its SHA-256 hash is stored, as a constant in the generated package spec `rest_compile_config`. The plain token is printed once, as the `REST_CLIENT_TOKEN="..."` line of the install output: put it into `apply.env` right away, it cannot be read back from the database.
- Re-running the installer keeps the token. Instead of the token it prints `# REST_CLIENT_TOKEN unchanged: ...`, and the value in your `apply.env` stays valid.
- To get a new token (lost, leaked, or as a routine), run in the target schema from SQL (SQL Workshop, SQLcl, SQL*Plus), with server output on:

  ```sql
  exec rest_compile.rotate_client_token
  ```

  It prints the new `REST_CLIENT_TOKEN="..."` line, and the old token stops working at once. `rotate_client_token` is not available over REST: called through a REST request it raises ORA-20010.
- After a rotation, the first request in a pooled ORDS session may fail with ORA-04068 (existing state of packages has been discarded). The client does not retry on its own: run the deployment or call again once.
- When `rest_compile_config` is missing or invalid (dropped, or an installation stopped before the token was created), every request is rejected. Run `exec rest_compile.rotate_client_token` to create a new token.
- Clients read the token from `REST_CLIENT_TOKEN`: dbFlow (`apply.sh`, `test_endpoints.sh`) from `apply.env` or the environment, where an environment variable wins. Keep `apply.env` private (`chmod 600 apply.env`), or provide the token as an environment variable in CI. Other clients, such as dbFlux, send the same token in the same header.

## Secure operation

Whoever holds the credentials of an installation can run any SQL and PL/SQL in its schema over the network, with that schema's privileges. Run it like any other deployment access to production:

**A dedicated deployment schema with minimal privileges.** rest_compile runs every statement with the privileges of the schema that owns it (definer's rights), and `impapp` imports only into that schema and its APEX workspace. Install it only into the application schema you deploy to, and give that schema only what the application needs: no DBA role, no `... ANY ...` system privileges, no grants on other schemas' objects it does not use. Use a schema that belongs to exactly one APEX workspace (see [Import target](#client-contract)). Do not install rest_compile into a schema that holds data or privileges for more than this application.

**Prefer OAuth.** With `install.sql` every request needs an OAuth access token (client credentials flow; the token expires) and the client token, and ORDS rejects a request without a valid access token before rest_compile runs. With `install_no_oauth.sql` the client token is the only protection. Use token only mode only where an OAuth client cannot be used.

**One OAuth client per pipeline.** The install script creates one OAuth client, `DBFLOW_REST_COMPILE_API_CLIENT`. Give every pipeline (and everyone who deploys by hand) a client of its own: the request log then names who called (`rcl_client`), and deleting one client cuts off one pipeline without touching the others. Create one in the target schema, with a name of your choice:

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

That pipeline's `REST_OAUTH_BASIC_B64` is `<client_id>:<client_secret>` in base64 on one line (`printf '%s' '<client_id>:<client_secret>' | base64 | tr -d '\n'`). Revoke it with `exec oauth.delete_client(p_name => 'DBFLOW_PIPELINE_PROD')` followed by `commit`. The client token is one per installation and shared by all clients; see [Client token](#client-token) to rotate it. `disable_oauth_protection.sql` deletes only `DBFLOW_REST_COMPILE_API_CLIENT`: delete the clients you created yourself.

**Take the module offline when you are not deploying.** The endpoints answer only while the ORDS module `com.dbflow.deploy` is published. Where deployments are rare, unpublish it after a deployment and publish it again right before the next one, in the target schema:

```sql
begin
  ords.publish_module(p_module_name => 'com.dbflow.deploy', p_status => 'NOT_PUBLISHED');  -- 'PUBLISHED' to take it online again
  commit;
end;
/
```

`apply.sh` does not do this for you. When a target is no longer deployed through REST at all, delete the module (`exec ords.delete_module(p_module_name => 'com.dbflow.deploy')`, then `commit`) and run `disable_oauth_protection.sql` to delete the OAuth client, the privilege and the role. Re-running the install script brings it back, with the same client token and a new OAuth client (see [Versioning and upgrades](#versioning-and-upgrades) for what it resets).

**Debug artefacts may contain secrets.** With `DBFLOW_DEBUG` set (`1`, `TRUE` or `YES`), `apply.sh` keeps a copy of everything it sends in `<LOG_PATH>/debug_<version>/`: the expanded SQL files with their defines substituted, the ZIP payloads and the APEX import files. They contain whatever the deployed scripts contain, such as passwords in a `create user` or values of defines. `DEBUG` (in `build.env` or the environment) traces every command with its values, the client token and the access token included. Use both only for troubleshooting, not in a pipeline whose output others can read, and delete the debug folder afterwards. Projects generated by dbFlow 4.0.0 or later list `<LOG_PATH>/debug_*` in `.gitignore` when `LOG_PATH` lies inside the project; for older projects add that line yourself.

**`http://` only with `REST_ALLOW_HTTP`.** Over `http://` the client token and the OAuth credentials travel unencrypted, so `apply.sh` refuses `http://` URLs unless `REST_ALLOW_HTTP=TRUE` (see [Client contract](#client-contract), Transport). Set it only for a local test instance without TLS, never for a target reached over a network you do not control. Keep `apply.env` private (`setup.sh` writes it with mode 600; for an older file run `chmod 600 apply.env`), or provide the secrets as environment variables in CI.

**What the log records.** `rest_compile_logs` gets one row for every request to an endpoint that changes the database (`compile`, `compileschema`, `impapp`, `rmstaticfile`), also when it is rejected: time, endpoint, file name, payload size and SHA-256, result, HTTP status, OAuth client name and remote address (see [Request log](#request-log)). It never stores the script content, the payload or any credential. Keep in mind:

- the read-only endpoints (`GET compile` and the exports) are not logged;
- `rcl_remote_ip` is the address ORDS sees: behind a reverse proxy or load balancer it is that of the proxy, so use the proxy's access log to find the caller;
- in token only mode `rcl_client` is empty, so the log cannot tell callers apart;
- the table lives in the deployment schema, so a deployment can change it too, and re-running the install script recreates it empty: copy rows you need to keep (e.g. for an audit) to a place outside the schema, and clean up old rows yourself.

## Testing the installation

`test_endpoints.sh` runs a non-destructive smoke test suite against a live installation. It verifies the OAuth flow, the privilege protection, the header parameter bindings of every endpoint, the version/`api_level` contract, and the content-type discrimination of the export endpoints (ZIP on success, JSON on error). It is the recommended check after every run of the install script — initial install or upgrade.

It requires `curl`, `jq`, and `unzip`, plus the connection variables the install script prints (see [Install output](#install-output-the-applyenv-lines)): `REST_SQL_URL`, `REST_USES_OAUTH`, in OAuth mode `REST_OAUTH_TOKEN_URL` and `REST_OAUTH_BASIC_B64`, and the client token `REST_CLIENT_TOKEN`, which the install script prints only on the first install (`rest_compile.install_client_token`, see [Client token](#client-token)):

```bash
./test_endpoints.sh   # loads REST_SQL_URL, REST_CLIENT_TOKEN, REST_USES_OAUTH (and the OAuth variables) from apply.env
```

The script looks for the nearest `apply.env` in the current folder and its parents and loads it itself. Variables already exported in the environment win over the same variable in `apply.env`; when `REST_SQL_URL` is exported, `apply.env` is not loaded at all.

Tests for the export endpoints need existing objects to export. They are skipped unless the corresponding fixture variables are set:

```bash
TEST_APP_ID=123 TEST_PLUGIN_NAME=DE.MYCOMPANY.REGION \
TEST_MODULE_NAME=api TEST_TABLE_NAME=EMPLOYEES ./test_endpoints.sh
```

Nothing is imported, removed, or changed in the target schema; the only executed payload is a `begin null; end;` block sent to `POST compile`. The script exits with the number of failed tests (`0` = all green). Against an installation below `api_level` 4 it stops at the version check with a hint to re-run the install script, as dbFlow's `apply.sh` does.

## Scope and intended use

`rest_compile` is designed to support controlled remote compilation and deployment of database artifacts when conventional database connections are not available. It is not intended to replace full-access deployment pipelines in environments where standard dbFlow deployment via SQL*Net is possible.

The component is best suited for:

- remote installation of SQL and PL/SQL objects
- controlled delivery of single-file deployment artifacts
- integration with dbFlow-based deployment workflows in web-only environments

## Deliverable note

This `readme.md` is intended to be distributed together with `install.sql`. The SQL script installs the technical runtime; this document explains its purpose, operating model, and typical use case from a customer perspective.
