# A deployment stops on errors, not on compile errors

Until now a failing schema clearing, a failing install file or a failing REST call never stopped a deployment: SQL*Plus exited 0 (or `apply.sh` lost the return code), and REST errors were only printed, so a deployment could finish "green" on a half-dropped or half-installed schema. dbFlow now stops the deployment on the first SQL error, in both connection modes, but **not** on an object created with compilation errors (ORA-24344): that is a warning, the deployment goes on, and the schema compile at the end of the deployment gets the chance to resolve it once all objects are in place. In SQLNET mode this is `WHENEVER SQLERROR EXIT` (SQL*Plus already treats compilation errors as warnings). In REST mode rest_compile logs an ORA-24344 statement as a warning and carries on with the next statement, exactly like SQL*Plus, so `success:false` from rest_compile always means a real error and `apply.sh` aborts on it.

## Considered Options

- **Keep going on every error, as before**: rejected, because a deployment that reports success on a broken schema can't be trusted, least of all in CI mode where nobody reads the log.
- **Stop on compile errors too**: rejected, because objects often compile only once their dependencies, deployed later in the same run, are in place; stopping would make the deployment order fragile.
- **In REST mode, let `apply.sh` ignore ORA-24344 but keep rest_compile stopping at it**: rejected, because the statements after the failing one in the same file (grants, comments, indexes) would be silently skipped, which SQL*Plus never does.

## Consequences

- Pipelines that used to go green despite errors now go red: a breaking change for 4.0.0. Typical causes are a missing FLASHBACK ARCHIVE ADMINISTER privilege for flashback-archived tables, and AQ queue tables, which schema clearing can't drop yet.
- Taking APEX apps and REST modules offline before the deployment, and publishing the REST modules after it, follow the same rule: a SQL error stops the deployment (#89). Setting the apps available again is cleanup at the very end: an error there is logged as a failure line and the deployment goes on. A missing workspace, app or REST module (no_data_found) is still only reported.
- An abort while taking apps and REST modules offline leaves the system half offline: apps disabled before the failing one stay UNAVAILABLE and modules stay NOT_PUBLISHED, because the deployment stops before `set_apps_available` and the final publish run. They have to be re-enabled by hand (or by a successful redeploy). An abort when publishing at the end means the deployment itself is installed and only the REST modules are unpublished; the failure line says so.
- The rest_compile response contract changes (compile problems arrive with `success:true`), which is covered by the `api_level` 4 minimum.

## Amendment: unterminated statement at the end of a file (#91)

In REST mode, a statement still open at the end of a file (no `;` or `/` line where it needs one) is not run, because SQL*Plus does not run it either. rest_compile reports it as a `WARNING` (statement type `INCOMPLETE`) and keeps `success:true`, so the deployment goes on as it does in SQLNET mode. `apply.sh` prints that warning without the ORA-24344 label, as it is no compile problem.

The same holds for the end of every file pulled in with `@`/`@@` (#102): `apply.sh` writes a file-end marker line (`-- dbflow:end-of-file <file>`) after each expanded file, and rest_compile ends the file there, so a statement left open in an included file is reported with that file's name (log entry field `file_name`, which `apply.sh` uses as the problem line's file) and does not run into the next file.

Two differences from SQL*Plus are known and accepted. rest_compile discards the open text at the file-end marker, whereas SQL*Plus keeps it in its buffer, so a `/` line in the parent file right after the `@` line runs it there; in REST mode that `/` runs nothing. And text still open in the parent file at an `@` line is merged with the text of the included file and, if it stays open, reported under the included file's name: the marker ends a file, it does not mark where the next one begins.

## Amendment: anonymous PL/SQL blocks without a `/` line (#103)

An anonymous PL/SQL block is a statement whose first code line starts with `begin`, `declare` or a `<<label>>`. Like SQL*Plus, rest_compile runs it only at its `/` line, not at the `;` after its outermost `end`. Before, rest_compile ran such a block at its `end;`, so a REST-only project could leave out the `/` and the same file did something different in SQLNET mode. We chose to match SQL*Plus and not keep the old behaviour, because the two modes should do the same thing. `exec`/`execute` lines still run without a `/`, as in SQL*Plus.

Without the `/`, SQL*Plus keeps taking the following lines into the block's buffer up to the next `/` line, then runs it all as one block, which fails: code after a block's final `end;` is always a parse error (PLS-00103), so none of it runs. rest_compile keeps that buffer rule. To tell whether a block took in code, it finds the block's outermost `end;` with a heuristic, not a PL/SQL parser: it counts `begin`, `declare` and local `procedure`/`function` bodies (their `is`/`as` also on a later line; a forward declaration ending in `;` opens none) against `end`s, leaving out `end if`/`end loop`/`end case` and the `end` of a `case` expression. The outcomes:

- **A `/` line ends a buffer in which the block took in code** (any line after its `end;` that is not blank or a comment, e.g. a `create table` or an `insert`): rest_compile runs the buffer, as SQL*Plus does. It fails to parse, so nothing of it runs, and the `ERROR` (statement type `BLOCK_OVERRUN`) says the block has no `/` line, lists the first lines it took in and names the file sent, followed by the database error. The response has `success:false`, so the deployment stops, as for any other error; statements before the block have run, none after it. If the buffer runs fine, the heuristic miscounted the block's `end;`: it is logged as `SUCCESS` like any other statement, so a miscount does no harm here.
- **The buffer with code taken in stays open to the end of the file, a file-end marker or a `.` line**: rest_compile does not run it, as SQL*Plus does not. It logs the `BLOCK_OVERRUN` `ERROR` (what ended the buffer, the first lines taken in, the statement preview cut back to the block's `end;`) and stops with `success:false`. At a marker the log entry has the included file's `file_name`, and `apply.sh` prints the problem line with it.
- **Only blanks or comments after its `end;`, at the end of a file or at a file-end marker**: the block is not run and is reported as the `INCOMPLETE` `WARNING` from #91; `success` stays true and the deployment goes on.
- **A `.` line** on its own (outside a string or comment) ends the buffer without running it, as in SQL*Plus. What it ends is reported like the end of a file: an `INCOMPLETE` `WARNING` that says it was ended by a `.` line, or the `BLOCK_OVERRUN` `ERROR` if a block had taken in code.

An `ERROR` and not a `WARNING` for a block that took in code, because the code it took in (often a whole rest of the file) does not run, and SQL*Plus fails on it too; the INCOMPLETE `WARNING` stays for the harmless case of a lone block a REST-only project left without its `/`. REST-only projects that left out the `/` after blocks have to add it: a breaking change for 4.0.0.

Known gaps, accepted:

- In SQL*Plus a `/` line after a `.` line runs the buffer; in rest_compile the `.` line has discarded it and that `/` runs nothing.
- When the `/` line that ends a block with code taken in is in an `@`/`@@`-included file, the `ERROR` names the file sent, not the included file: the file-end marker comes after that `/` line, and it ends a file but does not mark where it begins.
- A miscount by the heuristic is harmless only at a `/` line. A valid block whose `end;` it miscounts and that has no `/` line at the end of a file, a file-end marker or a `.` line gets the `BLOCK_OVERRUN` `ERROR` instead of the `INCOMPLETE` `WARNING`. It is not run either way; adding the `/` makes it run.

## Amendment: invalid input is answered with HTTP 400 (#130, #131)

A compile problem or a failing statement is still answered with HTTP 200 and JSON (`success:false` for an error), so `apply.sh` reads the outcome from the body. Invalid input is different: it is rejected before anything runs, with HTTP 400. `compileschema` answers 400 for an `enable-warnings` value that is not a `dbms_warning` setting, or that `dbms_warning` refuses; nothing is compiled and the session's warning setting stays as it was. `impapp` answers 400 for a target workspace or schema other than the module's own, and when the schema belongs to several workspaces and no `target-workspace` chooses one; nothing is imported. A wrong or missing client token stays 401. A rejection (400 or 401) always has the same body: `{success:false, error:<reason phrase>, status:<HTTP status>, message}`.
