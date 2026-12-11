# Is `install.sql` in sync, and is re-running it a safe upgrade?

Research for [#43](https://github.com/MaikMichel/dbFlow/issues/43) (map #36). Based on `develop` at `e69741c`.
All paths are relative to `scripts/setup/rest_compile/` unless noted.

## TL;DR

1. **Almost in sync.** Regenerating with `build_install.sh` gives the committed `install_no_oauth.sql` byte for byte, apart from the header lines (path and timestamp). The committed `install.sql` differs in one line of content. At `install.sql:3611`, `p_support_email` is a **hard-coded personal email address**, but the source `rest_compile_api_client.sql:20` says `v('APP_USER')`. So the committed artifact was generated from a local edit that was never committed (commit `6099e67`).
2. **`rest_compile_test.pks/pkb` should stay out of the installer.** It is a utPLSQL suite and needs utPLSQL in the target schema. It also deletes the `rest_compile_logs` data (`rest_compile_test.pkb:691`).
3. **Re-running `install.sql` is a mostly safe upgrade, but it does not run clean and it is not lossless.** The package, the ORDS module, the privilege and the OAuth client end up correct: version `1.3.1` / `api_level 3`, both underscore and hyphen headers bound, and the client id and secret kept. But:
   - the log table and its data are dropped (documented in `readme.md`). `drop table if exists` is also 23ai-only syntax;
   - `ords.create_role` is not guarded, so it raises an error on every re-run (nothing is lost; the script carries on);
   - **the `x-dbflow-token` changes**. 1.0/1.1 had no token, and 1.2 used a different hash formula. After the upgrade, every caller has to update `REST_CLIENT_TOKEN` in `apply.env` or get HTTP 401;
   - if `disable_oauth_protection.sql` ran before, re-running `install.sql` recreates the role and the privilege but **does not grant the role to the existing client again**.

## Part 1: generator vs. committed files

Method: copy the directory to a temp dir, run `bash build_install.sh` and `diff` against the committed files.

| File | Result |
|---|---|
| `install_no_oauth.sql` | Only lines 2–3 differ (`-- Source definition:` path and `-- Generated at:` timestamp). Content is identical. |
| `install.sql` | Lines 2–3 as above, **plus line 3611**: committed `p_support_email => '<personal address>'`, generated `p_support_email => v('APP_USER')`. |

History: `git log -p 6099e67` ("Update installation scripts for REST compile") changes only the two generated files. Its header says `Source definition: .dbFlow/scripts/setup/rest_compile/install.def`, so the script was run from a consuming project's `.dbFlow` submodule. That copy had a locally edited `rest_compile_api_client.sql`, and the edit never reached the source. Everything else is in sync with the current sources, including the package-body changes of `5693c82` ("Fix split nested anonymous blocks").

Notes:
- `v('APP_USER')` is NULL outside an APEX session (SQL*Plus/SQLcl). According to the OAUTH reference, `p_support_email` is `DEFAULT NULL` and optional. So the source version works, and the hard-coded address is not needed. Fix: regenerate `install.sql` from the committed sources. Alternatively, decide on a neutral default and put it in the source.
- The generator is not reproducible: every run changes the header (path and timestamp), so any CI "is it in sync" check has to ignore lines 2–3. Better: drop the timestamp and print the def file name only.
- `readme.md` says `api_level 3` is "version 1.3.0". `rest_compile.pks:60` says `1.3.1`. This is cosmetic.

### Should `rest_compile_test.pks/pkb` be in the installer?

No. Evidence:
- `rest_compile_test.pks:1-4` uses utPLSQL annotations (`--%suite`, `--%rollback(manual)`, `--%beforeall`), and the body has 112 `ut.expect` calls. On a target without utPLSQL (the normal ORDS/APEX-only customer schema) the body would not compile.
- `rest_compile_test.pkb:691` runs `delete from rest_compile_logs;`, which wipes the trace data in production.
- Neither `install.def` nor `install_no_oauth.def` lists them, and no script references them (`grep -r rest_compile_test` finds only the two files themselves).

Recommendation: keep them out. If they should be installable for development, add a separate `install_tests.def` → `install_tests.sql`.

## Part 2: re-running `install.sql` over an older install

### Older versions (reconstructed from `git log -p`)

| Version | Commit | `c_version` / `c_api_level` | Relevant differences |
|---|---|---|---|
| 1.0 | `f130207` (2026-04-22), plus `2bd6c8f`, `a21db8d`, `ea4e5e6` | none (clients treat it as level 0) | `compile` + `impapp` only, underscore headers, no token |
| 1.1 | `0e5366f` (2026-06-13) | `1.1.0` / 1 | export/compileschema endpoints, no token |
| 1.2 | `89e93fc`, `25512c5` (2026-06-15/16) | `1.2.0` / 2 | `x-dbflow-token` read via `owa_util.get_cgi_env('HTTP_X_DBFLOW_TOKEN')`; token = `sha256(instance_url \| SESSION_USER \| workspace)` |
| 1.3.1 | `662141f` (2026-07-02) | `1.3.1` / 3 | hyphen header aliases, token bound as an ORDS header parameter; token = `sha256(CURRENT_USER \| workspace)` (`rest_compile.pkb:2479-2493`) |

`rest_compile_logs.sql`, `rest_compile_api_role.sql` and `rest_compile_api_priv.sql` are unchanged since 1.0.

### Statement by statement

Line numbers: source file first, then the line in the committed `install.sql`.

| # | Statement | Idempotent? | Effect on re-run over 1.0–1.2 |
|---|---|---|---|
| 1 | `drop table if exists rest_compile_logs;` (`rest_compile_logs.sql:1`, `install.sql:12`) | Runs again, but **destructive** | **All log rows are lost** (this is documented in `readme.md` "Versioning and upgrades"). With no `purge`, the old table goes to the recycle bin and can be recovered with `flashback table ... to before drop rename to ...`. `IF EXISTS` needs Oracle 23ai. **On 19c/21c the statement fails** with a syntax error. Then #2 fails with ORA-00955, so on those releases the table and data are kept by accident. A fresh install on 19c still works, because #1 fails harmlessly and #2 succeeds. |
| 2 | `create table rest_compile_logs (...)` (`rest_compile_logs.sql:2`, `install.sql:13`) | Only after #1 | Creates an empty table with the same columns as all earlier versions, so no shape change is needed. |
| 3 | `create or replace package rest_compile` / `package body` (`rest_compile.pks:1`, `rest_compile.pkb:1`; `install.sql:31`, `:126`) | Yes | Version becomes `1.3.1` / `api_level 3` (`rest_compile.pks:60-61`). Pooled ORDS sessions that hold the old package state get ORA-04068 once on their next call (package globals `g_client_token` and `g_request_token`). This is transient. |
| 4 | `ORDS.DEFINE_MODULE('com.dbflow.deploy', ...)` and the `DEFINE_TEMPLATE/HANDLER/PARAMETER` calls after it (`com.dbflow.deploy.module.sql:18-904`, `install.sql:2648-`) | Yes | Per the ORDS reference, DEFINE_MODULE replaces an existing module and all its templates, so the module is rebuilt cleanly with nothing left over. Nothing is lost: every 1.2 template and handler is redefined (11 handlers in both versions). All 25 underscore parameters from 1.2 are still defined with the same bind names. 35 parameters are added (24 hyphen aliases plus 11 `x-dbflow-token`). All 24 handler arguments use `coalesce(:x_hy, :x)`, so underscore headers are still accepted, and the hyphen form takes precedence. |
| 5 | `ords.create_role('DBFLOW_REST_COMPILE_API_ROLE')` (`rest_compile_api_role.sql:3`, `install.sql:3550`) | **No** | No existence check. The ORDS reference does not say what happens on a duplicate. The REST counterpart (`POST /ords/rest/roles/`) documents **409 Conflict** when the role exists, so the PL/SQL call is expected to raise. The anonymous block fails and its `commit` is skipped. SQL*Plus/SQLcl without `whenever sqlerror exit` and APEX SQL Workshop carry on, so nothing is lost, but the run reports an error. *Not verified against a live ORDS.* Fix: wrap it in `if not exists (select 1 from user_ords_roles where name = ...)` or in `exception when others` with a name check. |
| 6 | `ords.define_privilege('DBFLOW_REST_COMPILE_API_PRIV', roles, patterns, ...)` (`rest_compile_api_priv.sql:9`, `install.sql:3573`) | Yes | Per the ORDS reference, an existing privilege "and any existing patterns and any associations with modules and roles will be replaced". The script passes the same role and pattern `/dbflow/deploy/*`, so the result is identical. The reference does not say whether OAuth client→privilege links (from `create_client(p_privilege_names => ...)`) survive. This is likely harmless: for client_credentials, access comes through the role grant (#7), which is not touched. *Not verified live.* |
| 7 | `oauth.create_client` + `oauth.grant_client_role` (`rest_compile_api_client.sql:15-30`, `install.sql:3605-3620`) | Yes (guarded by `count(*)` on `user_ords_clients`) | An existing client is kept: the same `client_id`/`client_secret`, so `REST_OAUTH_BASIC_B64` stays valid, and existing bearer tokens are not revoked. **Weakness:** the role grant sits inside the same `if l_exists = 0` branch. If the role was deleted in the meantime (`disable_oauth_protection.sql:15`, `ords.delete_role`, which per the reference also deletes the role's associations), the recreated role is **not granted to the existing client** again. The client then gets 401/403 until the grant is repeated by hand. Fix: move `grant_client_role` out of the guard, and guard it on its own. |
| 8 | Token print-out (`rest_compile_api_client.sql:52-67`) | Yes | Prints the **new** `REST_CLIENT_TOKEN`. It **differs from the 1.2 value** (the formula changed in `662141f`), and 1.0/1.1 had no token at all. Until `apply.env` is updated, every request returns 401 "Invalid or missing x-dbflow-token header" (`rest_compile.pkb:44-57`). `g_client_token` is NULL only when the init query fails. |

### Answers to the ticket's checklist

- **Idempotent DDL:** yes for the package, the module, the privilege and the client. No for `create_role` (raises an error, nothing lost) and for the log table (dropped by design; syntax is 23ai-only).
- **Clients/roles/privileges/tokens kept:** the client, its secret and its role grant are kept. The role is left as it was (its create fails). The privilege is redefined to the same content. OAuth bearer tokens are not touched. The **`x-dbflow-token` is not kept**: from 1.0/1.1 it is introduced, and from 1.2 it changes, so `apply.env` must be updated.
- **Log table and data:** lost on 23ai (recoverable from the recycle bin); kept on 19c/21c only because the drop fails.
- **Module ends at `api_level 3` / `1.3.1`:** yes (`rest_compile.pks:60-61`). `GET /compile` reports it through `get_info_rest` (`rest_compile.pkb:1194-1195`).
- **Underscore headers still accepted:** yes. All 1.2 underscore parameters are still defined, and each handler coalesces hyphen first, then underscore.
- **`install_no_oauth.sql` over an OAuth install:** the module is redefined, but the pattern-based privilege still protects `/dbflow/deploy/*`. `disable_oauth_protection.sql` has to run first, as `install_no_oauth.def:4` says.

### Suggested follow-ups (for the implementation ticket, #47)

1. Regenerate `install.sql` from the committed sources (removes the personal address).
2. Guard `create_role`, and make `grant_client_role` run independently of client creation.
3. Keep the log table across upgrades: create it only when it does not exist, instead of drop and recreate. Or make the drop explicit and optional. This also removes the 23ai-only syntax.
4. Point out in `readme.md` and in the script output that the upgrade changes `REST_CLIENT_TOKEN`.
5. Make `build_install.sh` output reproducible: no timestamp, only the def file name.

## Sources

- Repo files at `develop` `e69741c`: `build_install.sh`, `install.def`, `install_no_oauth.def`, `install.sql`, `install_no_oauth.sql`, `rest_compile*.sql/pks/pkb`, `com.dbflow.deploy.module.sql`, `disable_oauth_protection.sql`, `readme.md`; `apply.sh:517-518`, `setup.sh:869`.
- Git history: `git log -p` on the files above (commits `f130207`, `2bd6c8f`, `a21db8d`, `ea4e5e6`, `0e5366f`, `89e93fc`, `25512c5`, `662141f`, `5693c82`, `6099e67`).
- Regeneration run: `build_install.sh` executed on a temp copy, then `diff` against the committed files.
- [ORDS PL/SQL Package Reference (26.3)](https://docs.oracle.com/en/database/oracle/oracle-rest-data-services/26.3/orddg/ORDS-reference.html): DEFINE_MODULE / DEFINE_TEMPLATE / DEFINE_HANDLER / DEFINE_PARAMETER / DEFINE_PRIVILEGE replace semantics; DELETE_ROLE removes associations; CREATE_ROLE says nothing about duplicates.
- [OAUTH PL/SQL Package Reference (23.2)](https://docs.oracle.com/en/database/oracle/oracle-rest-data-services/23.2/orddg/OAUTH-reference.html): `p_support_email` `DEFAULT NULL`; `p_name` "Must be unique"; GRANT_CLIENT_ROLE semantics.
- [ORDS REST API: Create an ORDS role](https://docs.oracle.com/en/database/oracle/oracle-rest-data-services/24.1/orrst/op-ords-rest-roles-post.html): 409 when the role exists.
- Not verified against a live database: the duplicate-role exception (#5), and whether client→privilege links survive DEFINE_PRIVILEGE (#6).
