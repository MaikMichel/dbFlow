# How the flashback fix and "Harden drop_all" combine in `lib/drop_all.sql`

Research for #41 (map #36). Sources: local git history of this repo (`origin/master` at `8ea3253`, `origin/develop` at `e69741c`, merge base `348afb8`) and a trial merge (`git merge --no-commit --no-ff origin/master` on top of `origin/develop`, then aborted). Oracle facts are cited to the Oracle Database documentation; anything not run against a database is marked as such.

## TL;DR

- **The premise was slightly off.** `lib/drop_all.sql` **merges cleanly**. The two changes touch different hunks. Both conflicts from `master` -> `develop` are in **`apply.sh`**, and both are **whitespace-only** (blank line vs. line with trailing spaces). They come from PR #31 (`e76029f`), not from the drop_all work. Resolve them by taking `develop`'s side (`git checkout --ours apply.sh`).
- The clean auto-merge of `drop_all.sql` is **functionally OK**, but has a few correctness gaps. `research/drop_all.merged.sql` is the proposed file: the auto-merge result plus fixes for those gaps (see "Proposed merged file").
- Disabling a flashback archive (`ALTER TABLE ... NO FLASHBACK ARCHIVE`) needs the **`FLASHBACK ARCHIVE ADMINISTER`** system privilege for the schema that runs `drop_all.sql`. Without it the script stops at the first archived table. `apply.sh` ignores the exit status, so INIT then carries on against a half-dropped schema.

## 1. What each change does

### master: `8ea3253` "Handle flashback archive when dropping tables in INIT mode" (PR #34)

Diff: `git show 8ea3253 -- lib/drop_all.sql`.

1. **Exclude flashback archive internals.** The object filter changes from two `NOT LIKE` predicates to `not regexp_like(object_name, '^(SYS_PLSQL_|ISEQ\$\$_|SYS_FBA_)')`, which adds `SYS_FBA_%`. A table with a flashback data archive (FDA) gets internal history tables in the owner's schema (`SYS_FBA_HIST_<obj#>`, `SYS_FBA_TCRV_<obj#>`, `SYS_FBA_DDL_COLMAP_<obj#>`), and you cannot drop those directly.
2. **Retry on ORA-55610.** Each `DROP` now runs in its own block. If the drop fails with `ORA-55610: Invalid DDL statement on history-tracked table` and the object is a TABLE, the block runs `ALTER TABLE "<name>" NO FLASHBACK ARCHIVE` and then repeats the `DROP`.
3. **Ignore ORA-00942.** "Table or view does not exist" is skipped with `continue`. The cursor is a snapshot, so an object that was already removed with another object would otherwise stop the run.
4. The cursor now also returns `object_type` and `object_name` so that the handler can use them.

### develop: `74a3b8c` "Harden drop_all"

Diff: `git show 74a3b8c`. Most of the hardening is in **`apply.sh`**:

- `run_sql_file` (SQLNET mode) now runs SQL*Plus/SQLcl with `< /dev/null`. If a script hits an undefined substitution variable or any other prompt, it gets EOF and can no longer hang on stdin.
- The log typo `DROPING` is fixed, and a closing `DROPPED ALL OBJECTS from schema ...` line is added.

In `lib/drop_all.sql`:

- `define MODE = '^2'` accepts the next positional argument. The script is called as `run_sql_file "${schema}" drop_all.sql false "${full_log_file}" "${version}" "${mode}"`, so it receives 3 positional args.
- A trailing `prompt done` / `prompt` marks the end of the script in the log.

> Side finding: `run_sql_file` does `shift 3` and then passes the remaining args, so `^1` = `full_log_file`, `^2` = `version` and `^3` = `mode`. In `drop_all.sql` the defines `VERSION = '^1'` and `MODE = '^2'` therefore hold the log file path and the version. Neither define is used in the script, so nothing breaks. If they are ever used, fix the names (or the argument order). In REST mode `run_sql_file_rest` does not get these args at all (`apply.sh`, `run_sql_file`).

### PR #31 (`e76029f`, "Develop (#31)"): is it already on develop?

`git cherry -v origin/develop origin/master` lists both `e76029f` and `8ea3253` as `+` (no patch-equivalent commit on develop). For `e76029f` that is only because #31 was squash-merged into master. Its **content is already on develop** through the original commits:

| #31 change | on develop? |
|---|---|
| `define_folders_and_schemas()` in `lib.sh`, re-called after extracting the patch (fix #30) | yes: `lib.sh:410`/`441`, `apply.sh` `extract_patchfile` (added by `5fbc068`) |
| user file numbering `02_create_*_logic.sql` / `03_create_*_app.sql` in `setup.sh` | yes: `setup.sh:1128-1137` |
| CHANGELOG 3.3.2 entry | yes |
| blank-line/whitespace edits in `apply.sh` | slightly different whitespace, and that is exactly where **the 2 conflicts** come from |

Trial-merge output:

```
CONFLICT (content): Merge conflict in apply.sh      <- 2 hunks, whitespace only
Auto-merging lib/drop_all.sql                       <- clean
```

The two `apply.sh` hunks (in `check_vars` and in `extract_patchfile` just before `define_folders_and_schemas`) differ only in an empty line vs. a line of spaces. Take `ours` (develop).

## 2. Correctness review of the combined SQL

The clean auto-merge contains both intents (the FDA handling plus `define MODE` / `prompt done`). Reviewing it turned up the following issues:

1. **Privileges for `NO FLASHBACK ARCHIVE`.** Per the Oracle docs (*Database Development Guide*, "Using Flashback Data Archive": "Disabling Flashback Data Archive for a Table"), the user needs the **`FLASHBACK ARCHIVE ADMINISTER`** system privilege (or SYSDBA) to disable FDA for a table. Enabling it only needs the `FLASHBACK ARCHIVE` object privilege on the archive, so a schema can easily have archived tables that it cannot un-archive. dbFlow connects as the target schema (directly or through the proxy `depl[schema]`). Proxy sessions use the *target schema's* privileges, so **the target schema** needs this privilege. It is a powerful system privilege; dbFlow's setup does not grant it (`scripts/setup/users/*.sql`), and it probably should not.
   - **What happens without it (PR #34 code):** the `ALTER` raises `ORA-01031: insufficient privileges`. The inner `when others then raise` re-raises it and the whole anonymous block stops. Objects that sort *after* that table (`TABLE` > `SYNONYM` ..., then `TYPE`, `VIEW`) are **not dropped**, and DDL already executed is committed. `drop_all.sql` has no `whenever sqlerror`, so SQL*Plus continues with `purge recyclebin`, lists the leftovers, and exits 0. `clear_db_schemas_on_init` does not check the return code anyway. It logs `DROPPED ALL OBJECTS` and INIT continues against a partially dropped schema, so you only see the failure later as "name is already used" errors.
   - Alternatives: a DBA runs `ALTER TABLE <schema>.<t> NO FLASHBACK ARCHIVE` before INIT, or uses `DBMS_FLASHBACK_ARCHIVE.DISASSOCIATE_FBA` (which also needs `FLASHBACK ARCHIVE ADMINISTER`, and is meant for schema evolution, not for dropping).
   - Disabling FDA **discards the table's history data**; the `SYS_FBA_*` tables are cleaned up by Oracle (docs, same chapter). INIT is destructive anyway, but this should be mentioned in the docs.
2. **The `^` regex anchor vs. `set define '^'`.** The script sets `^` as the SQL*Plus substitution character, and PR #34 writes the regex as `'^(SYS_PLSQL_|...)'`. SQL*Plus only substitutes when the define char is followed by a valid variable name character, and `(` is not one, so it most likely works. *Not verified at runtime*, and SQLcl's parser may differ. The proposal avoids the issue by using `LIKE ... ESCAPE '\'`, which is also exact (`_` is a wildcard in the original `LIKE 'ISEQ$$_%'`).
3. **Unquoted names in `DROP`, quoted names in `ALTER`.** The retry quotes the name but the `DROP` does not. A mixed-case or otherwise quoted table (`"MyTable"`) makes the `DROP` fail with ORA-00942, and **the new ORA-00942 handler then silently skips it**. Before PR #34 that was at least a visible error. The proposal quotes every name in the `DROP`.
4. **Minor.** The inner `exception when others then raise;` does nothing. `continue` inside the handler works (CONTINUE is allowed inside an exception handler within the loop), but `null` says the same thing more clearly. `when others` + `sqlcode` checks are replaced by named exceptions (`pragma exception_init`).

## 3. Proposed merged file

`research/drop_all.merged.sql`: the clean auto-merge (both intents) plus these changes:

- keeps develop's `define MODE = '^2'` and trailing `prompt done`;
- keeps master's FDA handling (`SYS_FBA_` exclusion, ORA-55610 -> `NO FLASHBACK ARCHIVE` -> retry, ORA-00942 skip);
- name filter as `LIKE ... ESCAPE '\'` in one `candidates` CTE (applied to both sides of the `MINUS`), with no `^` in SQL text;
- `DROP` statements use `"quoted"` names (consistent with the `ALTER`, and ORA-00942 can no longer hide real failures);
- logs a line when FDA is disabled for a table;
- on ORA-01031 during the `ALTER`, raises `ORA-20000` with the table name and the required privilege (`FLASHBACK ARCHIVE ADMINISTER`), keeping the original error stack.

Fail-fast behavior (stop at the first table that cannot be dropped) is kept on purpose, to match both PR #34 and develop.

Not verified: none of this was run against an Oracle database. Test cases before replacing `lib/drop_all.sql`:
(a) schema without FDA; (b) table with FDA, schema with `FLASHBACK ARCHIVE ADMINISTER`; (c) same without the privilege (expect ORA-20000 with a hint); (d) mixed-case table name; (e) run with SQLcl as `$SQLCLI`.

## 4. Follow-ups (outside `drop_all.sql`)

- `clear_db_schemas_on_init` should check `run_sql_file`'s return code, and `drop_all.sql` should use `whenever sqlerror exit failure` (after `set` lines). Otherwise a failed drop is still logged as `DROPPED ALL OBJECTS`. This changes behavior, so it is a separate decision.
- Correct the misleading `VERSION`/`MODE` define names (see the side finding above).
- Document that INIT on schemas with flashback archive needs `FLASHBACK ARCHIVE ADMINISTER`, or a DBA pre-step.
- Merge resolution for `master` -> `develop`: `git checkout --ours apply.sh` for the 2 whitespace conflicts. `lib/drop_all.sql` either takes the clean auto-merge or this proposal.
