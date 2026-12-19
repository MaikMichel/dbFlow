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
- the `rest_compile_logs` table, which stores the received payload and request metadata for traceability
- an ORDS module under `/dbflow/deploy/`
- REST handlers for script execution and APEX application import
- ORDS role and privilege definitions required to secure the endpoint

## How it works

For script deployment, dbFlow sends a file payload to the ORDS endpoint. `rest_compile` accepts plain text content and also supports ZIP payloads that contain exactly one file. The payload is normalized, split into executable statements, and then executed sequentially in the target schema.

The service returns a JSON response with execution status, statement counters, runtime information, and error details where available. This gives calling tools a machine-readable result that can be used for deployment feedback and troubleshooting.

## Endpoints

All endpoints live under the module base path `/dbflow/deploy/` and are protected by the same OAuth privilege:

| Method | Path | Purpose | Response |
|--------|------|---------|----------|
| GET  | `compile` | health check, returns `version` and `api_level` | JSON |
| POST | `compile` | execute a SQL/PLSQL payload (plain or ZIP) | JSON |
| POST | `impapp` | import an APEX application | JSON |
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

## Versioning and upgrades

`GET /dbflow/deploy/compile` returns the installed package version and an `api_level`. Clients such as dbFlux check this level before calling the newer endpoints and ask the user to upgrade when the installed package is too old. Installations created before version 1.1.0 return neither field, which clients treat as `api_level 0` (compile/impapp only). `api_level 3` (version 1.3.0) marks the availability of the hyphen header names described above.

Upgrading is done by re-running `install.sql` in the target schema (all objects are created with `create or replace`, the ORDS module definition is re-applied). The client token and the OAuth client are kept. Note that re-running the install script drops and recreates the `rest_compile_logs` table, so previously logged payloads are lost.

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

## Testing the installation

`test_endpoints.sh` runs a non-destructive smoke test suite against a live installation. It verifies the OAuth flow, the privilege protection, the header parameter bindings of every endpoint, the version/`api_level` contract, and the content-type discrimination of the export endpoints (ZIP on success, JSON on error). It is the recommended check after every `install.sql` run — initial install or upgrade.

It requires `curl`, `jq`, and `unzip`, plus the three connection variables printed by `rest_compile_api_client.sql`:

```bash
./test_endpoints.sh   # loads REST_SQL_URL, REST_OAUTH_TOKEN_URL, REST_OAUTH_BASIC_B64 from apply.env
```

The script looks for the nearest `apply.env` in the current folder and its parents and loads it itself. Variables already exported in the environment win over the same variable in `apply.env`; when `REST_SQL_URL` is exported, `apply.env` is not loaded at all.

Tests for the export endpoints need existing objects to export. They are skipped unless the corresponding fixture variables are set:

```bash
TEST_APP_ID=123 TEST_PLUGIN_NAME=DE.MYCOMPANY.REGION \
TEST_MODULE_NAME=api TEST_TABLE_NAME=EMPLOYEES ./test_endpoints.sh
```

Nothing is imported, removed, or changed in the target schema; the only executed payload is a `begin null; end;` block sent to `POST compile`. The script exits with the number of failed tests (`0` = all green). Against an installation older than 1.3.0 it stops at the version check with a hint to re-run `install.sql`, because the test suite sends the hyphen header names introduced with `api_level 3`.

## Scope and intended use

`rest_compile` is designed to support controlled remote compilation and deployment of database artifacts when conventional database connections are not available. It is not intended to replace full-access deployment pipelines in environments where standard dbFlow deployment via SQL*Net is possible.

The component is best suited for:

- remote installation of SQL and PL/SQL objects
- controlled delivery of single-file deployment artifacts
- integration with dbFlow-based deployment workflows in web-only environments

## Deliverable note

This `readme.md` is intended to be distributed together with `install.sql`. The SQL script installs the technical runtime; this document explains its purpose, operating model, and typical use case from a customer perspective.
