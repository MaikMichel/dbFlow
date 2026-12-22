---
name: dbflow-exec-sql
description: Run SQL or PL/SQL against this dbFlow project's database with .dbFlow/exec-sql.sh. Use to compile a package, type or view from db/<schema>/, check what a query returns, or run an anonymous block while debugging.
metadata:
  dbflow-version: "4.0.0"
---

# dbflow-exec-sql

`.dbFlow/exec-sql.sh` connects the way `.dbFlow/apply.sh` does: same `apply.env`, same stored passwords, same proxy and project-mode rules. Use it for every ad-hoc statement instead of building a `sqlplus` or `sql` command line yourself.

It changes the database the project's own `apply.env` points to, normally the development database. A full deployment (init, patch, hooks, APEX import) belongs to the `dbflow-apply` skill, not here.

## Steps

1. Pick the schema folder: the `<schema>` argument is a folder under `db/`.
   - `SINGLE`: the one folder, it must equal `APP_SCHEMA`. The run always connects as `DB_APP_USER`.
   - `MULTI`: one of `APP_SCHEMA`, `DATA_SCHEMA`, `LOGIC_SCHEMA` (see `build.env`).
   - `FLEX`: any schema folder under `db/`.
2. Run it from the project root, with a file or an inline statement:

   ```bash
   ./.dbFlow/exec-sql.sh <schema> db/<schema>/sources/packages/my_package.pkb
   ./.dbFlow/exec-sql.sh <schema> "select count(*) from my_table;"
   ./.dbFlow/exec-sql.sh <schema> $'begin\n  my_package.recompile;\nend;\n/'
   ```

   `<command>` counts as a file when that path exists, otherwise it runs as inline SQL. Quote a PL/SQL block so its newlines survive and the closing `/` stays on its own line.
3. Read the result: the exit code is the SQL client's, and its output comes back as is. The step is done when the exit code is 0 and the output holds no `ORA-`, `PLS-` or `SP2-` error. After compiling a unit, query `user_errors` for it.

## When it stops

- **Exit code 2 with a message about a proxy in `SINGLE`**: the folder name differs from `DB_APP_USER` and a 3.3.x proxy grant is still in place. Hand this to the user: set `DB_APP_USER` to the schema owner or switch to `PROJECT_MODE=MULTI`. Leave `DBFLOW_<SCHEMA>_PWD` alone, it is no fix here.
- **A missing password**: the run never reads one from stdin. Ask the user to put it in `apply.env` or the environment.
- **`CONN_MODE=REST`**: `exec-sql.sh` works over SQL*Net only; tell the user.
- **`NAME, ... <- environment`** in the output: these variables came from the environment and win over `apply.env`. Check that they still point to the database you mean.

`./.dbFlow/exec-sql.sh --help` lists the syntax. Connections and environment variables: `.dbFlow/docs/deployment.md` (sections "CI mode", "Environment overrides apply.env").
