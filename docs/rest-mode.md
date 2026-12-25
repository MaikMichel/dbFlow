# REST mode

## What REST mode is

In **REST mode**, `apply.sh` deploys over HTTPS instead of a SQL*Net connection. On the target database, a PL/SQL package called **rest_compile** receives the files and runs them.

```mermaid
flowchart LR
  A[apply.sh] -->|HTTPS| B[ORDS] --> C[rest_compile] --> D[(Target schema)]
```

**When you need it:** when the database can be reached only through ORDS, for example a hosted APEX workspace such as oracleapex.com, or a customer who does not open SQL*Net for you. If SQL*Net is possible, use SQL*Net.

**In short:**

1. Generate the project with connection mode `REST`.
2. Install rest_compile in the target schema, once and by hand. There is no `setup.sh --install` in REST mode.
3. Copy the lines it prints into `apply.env`.
4. Build and apply as usual.

The [REST tutorial](tutorial-rest.md) goes through these steps with an example.

**Limit:** REST mode works for `SINGLE` projects only, because rest_compile runs everything in the one schema it is installed in. `setup.sh` refuses `REST` for the other project modes.

The endpoints and the rules for other clients are described in the readme of rest_compile: [Client contract](https://github.com/MaikMichel/dbFlow/blob/4.0.0/scripts/setup/rest_compile/readme.md#client-contract) (also `db/_setup/rest_compile/readme.md` in your project).

## Requirements

- **On the machine that runs `apply.sh`:** `curl`, `jq` and `zip` (see [Requirements](setup.md#requirements)).
- **On the target:** ORDS, and a schema that is REST-enabled (`ords.enable_schema`). Otherwise the install script stops with an error.
- **For APEX applications:** the schema belongs to exactly one APEX workspace (see [What a REST deployment does](#what-a-rest-deployment-does)).

## Installing rest_compile

**1. Find the script.** `setup.sh --generate` puts the one for your mode into `db/_setup/rest_compile/`:

| `REST_USES_OAUTH` | Script |
|-------------------|--------|
| `TRUE` (default) | `db/_setup/rest_compile/install.sql` (OAuth mode) |
| `FALSE` | `db/_setup/rest_compile/install_no_oauth.sql` (token-only mode) |

**2. Run it in the target schema**, either in SQL Workshop > SQL Scripts > Upload and run, or with SQLcl or SQL*Plus connected as that schema. In SQLcl and SQL*Plus, switch on the output first. Otherwise you do not see the lines you need in the next step, or they are cut in two:

```sql
set serveroutput on linesize 500
@db/_setup/rest_compile/install.sql
```

**3. Copy the lines it prints into `apply.env`:**

| Line | Good to know |
|---|---|
| `REST_SQL_URL`, in OAuth mode also `REST_OAUTH_TOKEN_URL` | They contain the **ORDS alias** of the schema (`user_ords_schemas.pattern`), not the workspace name. SQLcl and SQL*Plus do not know the address of the server and print `https://<ords-host>/ords/`. Replace that with your ORDS base URL |
| `REST_OAUTH_BASIC_B64` | OAuth mode only: the credentials of the OAuth client `DBFLOW_REST_COMPILE_API_CLIENT` |
| `REST_CLIENT_TOKEN` | The **client token** |

!!! warning "The client token is printed only once"

    Put it into `apply.env` or the secrets of your pipeline right away. The database keeps only its hash, so it cannot be read again. If you lose it, [rotate it](#rotating-the-client-token).

**4. Check the installation** (optional):

```bash
.dbFlow/scripts/setup/rest_compile/test_endpoints.sh
```

It reads the connection from `apply.env`, changes nothing on the target and exits with the number of failed tests. It needs `curl`, `jq` and `unzip`. How to give it objects to export is in the readme of rest_compile.

### Refreshing the copy { #refreshing-the-copy }

After an update of dbFlow, or when you change `REST_USES_OAUTH`, refresh the scripts in `db/_setup/rest_compile/` and commit them:

```bash
.dbFlow/setup.sh --refresh-rest-setup
```

It takes the script for the mode in `REST_USES_OAUTH` and removes the one of the other mode. `apply.sh` warns you when the copy is out of date or belongs to the other mode, but never changes it.

## OAuth mode or token-only mode

| | OAuth mode | Token-only mode |
|---|---|---|
| Install script | `install.sql` | `install_no_oauth.sql` |
| `REST_USES_OAUTH` | `TRUE` | `FALSE` |
| Every request sends | an OAuth access token (client credentials flow against `REST_OAUTH_TOKEN_URL` with `REST_OAUTH_BASIC_B64`) **and** the client token | the client token |
| Who rejects a stranger | ORDS, before rest_compile runs, and rest_compile | rest_compile |

**Use OAuth mode wherever you can.** The access token expires, ORDS checks it before any code of rest_compile runs, and each pipeline can get its own OAuth client (see [Secure operation](#secure-operation)). Token-only mode is for places where you cannot create an OAuth client, as on some hosted APEX instances.

**From OAuth mode to token-only mode:**

1. Run `.dbFlow/scripts/setup/rest_compile/disable_oauth_protection.sql` in the target schema. It deletes the OAuth client `DBFLOW_REST_COMPILE_API_CLIENT`, the privilege and the role.
2. Set `REST_USES_OAUTH=FALSE` in `apply.env`.
3. Run `.dbFlow/setup.sh --refresh-rest-setup`.

**Back to OAuth mode:**

1. Set `REST_USES_OAUTH=TRUE` in `apply.env` and run `.dbFlow/setup.sh --refresh-rest-setup`.
2. Run `install.sql` in the target schema. It creates the role, the privilege and the OAuth client again.
3. Copy the printed OAuth lines into `apply.env`.

The client token stays the same in both directions.

## Configuring apply.env

`setup.sh --generate` (or `setup.sh --apply`) with connection mode `REST` asks for the ORDS base URL (such as `https://oracleapex.com/ords`) and the ORDS alias, and builds both URLs from them. The result looks like this:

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

- `REST_CLIENT_TOKEN` is **required** in both modes.
- In a pipeline, keep `REST_CLIENT_TOKEN` and `REST_OAUTH_BASIC_B64` in the secrets, not in a file. Variables in the environment [win over `apply.env`](deployment.md#environment-overrides-applyenv).
- `APP_ID_MAP` gives each APEX application its id on the target. `APP_OFFSET` has no effect in REST mode. See [APEX import targets](deployment.md#apex-import-targets).
- `REST_PROXY` and `REST_ALLOW_HTTP` are described below.

Every variable, with its default, is listed in [Configuration](configuration.md#rest). `setup.sh` writes `apply.env` so that only you can read it (mode 600). If yours was written by an older version, run `chmod 600 apply.env`.

## Proxies and CDNs

**You reach the internet through a proxy.** Set `REST_PROXY`, for example `REST_PROXY=http://proxy:3128`.

**A proxy or CDN stands in front of ORDS.** Many of them, such as Akamai or nginx with its default settings, silently drop HTTP headers with an underscore in the name. `apply.sh` therefore writes all headers with hyphens (`file-name`, `target-app-id`, `x-dbflow-token`). If you write your own client, do the same (see the [Client contract](https://github.com/MaikMichel/dbFlow/blob/4.0.0/scripts/setup/rest_compile/readme.md#client-contract)).

**oracleapex.com** is behind Akamai, which rejects requests that do not look like a browser. `apply.sh` sends the headers of a browser with every request, so you do not have to do anything.

**Only `https://` is allowed.** With `http://`, the client token and the OAuth credentials would travel unencrypted. `apply.sh` stops before the first request if `REST_SQL_URL` or, in OAuth mode, `REST_OAUTH_TOKEN_URL` starts with it, even for `localhost`. For a local test instance without TLS, set `REST_ALLOW_HTTP=TRUE`. Never do that for a target you reach over a network you do not control.

The client token and the `Authorization` header are never part of the `curl` command line, so they do not show up in the process list.

## What a REST deployment does

`apply.sh` runs the same steps as over SQL*Net (see [apply](deployment.md#apply)), but each file goes to rest_compile as a request:

**First, a check.** `apply.sh` asks rest_compile for its **API level**. It stops with exit code 2, before it changes anything, if

- the server answers HTTP 401 or 403, which means that the credentials are wrong, or
- the API level is below 4, which means that rest_compile is too old (see [Upgrading rest_compile](#upgrading-rest_compile)). Higher levels are fine.

**Files.** `apply.sh` puts all files that an install file calls with `@` or `@@` into one script, replaces the `define` values and sends the result as a ZIP file. rest_compile runs it statement by statement. The `PROMPT` lines appear in the log, as with SQL*Plus.

**Errors.** The deployment stops at the first real error with a non-zero exit code. Any answer other than `success:true` is one. An object that is created with compilation errors (ORA-24344) is only a warning: the errors are printed, and the deployment goes on ([ADR 0004](adr/0004-stop-on-errors-not-on-compile-errors.md)).

**APEX applications** go into the workspace and schema that rest_compile belongs to. You can only choose the id, with `APP_ID_MAP`. If the schema belongs to several workspaces, applications cannot be imported.

**Schema clearing** works in REST mode too, see [Schema clearing](deployment.md#schema-clearing). The objects of rest_compile are kept (`REST_COMPILE`, `REST_COMPILE_CONFIG`, `REST_COMPILE_LOGS`).

**The request log.** Every request that changes the database gets a row in the table `rest_compile_logs`. It never contains the script itself (see [Secure operation](#secure-operation)).

## Upgrading rest_compile

To upgrade, run the current install script again. There is no separate upgrade script.

1. Update the dbFlow submodule.
2. Run `.dbFlow/setup.sh --refresh-rest-setup` and commit the refreshed `db/_setup/rest_compile/`.
3. Run the refreshed install script of your mode in the target schema, on every target.
4. Optionally run `test_endpoints.sh` against it.

| | After the upgrade |
|---|---|
| Client token | stays valid. The script prints `# REST_CLIENT_TOKEN unchanged: ...` |
| OAuth client | is kept, and gets its role back if that is missing |
| Request log | is **empty**. The table `rest_compile_logs` is dropped and created again, so copy the rows you need first |

## Rotating the client token

You need a new client token when the old one was lost or leaked, or because you change it regularly. Run this in the target schema, in SQL Workshop, SQLcl or SQL*Plus, with server output on:

```sql
exec rest_compile.rotate_client_token
```

It prints the new `REST_CLIENT_TOKEN="..."` line. Put it into `apply.env` or the secrets of your pipeline. The old token stops working at once. You cannot rotate the token over REST.

- **ORA-04068 after a rotation:** the first request can fail once with "existing state of packages has been discarded". Run the deployment again.
- **Every request is rejected:** the package `rest_compile_config`, which holds the hash of the token, may be missing or invalid, for example after an interrupted installation. Rotating the token creates it again.

## Secure operation

Whoever has the credentials can run any SQL and PL/SQL in the schema, over the network and with all privileges of that schema. Treat them like any other deployment access to production.

**The most important points:**

- Use a deployment schema with as few privileges as possible.
- Use OAuth mode, with one OAuth client per pipeline.
- Take the module offline when you do not deploy.
- Delete debug files after use.

### A schema with few privileges { #minimal-privileges }

rest_compile runs every statement with the privileges of the schema it is installed in. Install it only into the application schema you deploy to, and give that schema only what the application needs:

- no DBA role
- no `... ANY ...` system privileges
- no grants on objects of other schemas that it does not use
- exactly one APEX workspace

### One OAuth client per pipeline { #one-oauth-client-per-pipeline }

Prefer [OAuth mode](#oauth-mode-or-token-only-mode). In token-only mode, the client token is the only protection.

The install script creates one OAuth client, `DBFLOW_REST_COMPILE_API_CLIENT`. Give every pipeline, and everyone who deploys by hand, their own. Then the request log shows who called, and you can lock out one pipeline without touching the others. Create a client in the target schema, with a name of your choice:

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

The `REST_OAUTH_BASIC_B64` of that pipeline is the id and the secret in base64, on one line:

```bash
printf '%s' '<client_id>:<client_secret>' | base64 | tr -d '\n'
```

To lock the pipeline out again:

```sql
exec oauth.delete_client(p_name => 'DBFLOW_PIPELINE_PROD')
commit;
```

The client token is the same for all clients of an installation. `disable_oauth_protection.sql` deletes only the client `DBFLOW_REST_COMPILE_API_CLIENT`. Delete your own clients yourself.

### Take the module offline { #take-the-module-offline }

The endpoints answer only while the ORDS module `com.dbflow.deploy` is published. If you deploy rarely, unpublish it after a deployment and publish it again right before the next one. `apply.sh` does not do this for you. In the target schema:

```sql
begin
  ords.publish_module(p_module_name => 'com.dbflow.deploy', p_status => 'NOT_PUBLISHED');  -- 'PUBLISHED' to take it online again
  commit;
end;
/
```

If you no longer deploy to a target through REST at all, delete the module and then run `disable_oauth_protection.sql`:

```sql
exec ords.delete_module(p_module_name => 'com.dbflow.deploy')
commit;
```

The install script brings it back, with the same client token and a new OAuth client.

### Debug files may contain secrets { #debug-files-may-contain-secrets }

| Variable | What it does |
|---|---|
| `DBFLOW_DEBUG` (`1`, `TRUE` or `YES`) | keeps a copy of everything that is sent in `<LOG_PATH>/debug_<version>/`: the complete SQL files, the ZIP files and the APEX import files. They contain what your scripts contain, such as the password in a `create user` |
| `DEBUG` | prints every command with its values, including the client token and the access token |

Use them only to find an error, and never in a pipeline whose output others can read. Delete the debug folder afterwards. Projects generated by dbFlow 4.0.0 or later have `<LOG_PATH>/debug_*` in `.gitignore`. In older projects, add that line yourself.

### Protect the credentials { #protect-the-credentials }

- Keep `apply.env` private (mode 600), or give the secrets as environment variables in a pipeline.
- Use `http://` only for a local test instance (see [Proxies and CDNs](#proxies-and-cdns)).

### What the request log records { #request-log }

The table `rest_compile_logs` gets one row for every request that can change the database (`compile`, `compileschema`, `impapp`, `rmstaticfile`), also if it was rejected. A row contains the time, endpoint, file name, size, SHA-256, result, HTTP status, OAuth client and remote address.

It never contains the script or any credentials. To find out which file was deployed, compare its SHA-256.

Keep in mind:

- Requests that only read, such as the health check and the exports, are not logged.
- Behind a reverse proxy or load balancer, the remote address is the one of the proxy. Look into its access log to find the caller.
- In token-only mode the OAuth client is empty, so you cannot tell callers apart.
- The table is in the deployment schema. A deployment can change it, and an upgrade empties it. Copy rows you need for an audit to another place, and delete old rows yourself.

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
