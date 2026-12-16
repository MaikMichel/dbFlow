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

Without the `/`, SQL*Plus keeps taking the following lines into the block's buffer up to the next `/` line, then runs it all as one block, which fails. rest_compile keeps that buffer rule but does not run what it took in. The outcomes:

- **The block took in code after its `end;`** (any line that is not blank or a comment, e.g. a `create table` or an `insert`): rest_compile does not run it. It logs an `ERROR` (statement type `BLOCK_OVERRUN`) whose message names the file, says what ended the buffer (the next `/` line, a `.` line, or the end of the file) and lists the first lines it took in; the statement preview is the block up to its `end;`. The response has `success:false`, so the deployment stops, as for any other error. Statements before the block have run, none after it run. This holds whether a `/` line comes later or the buffer stays open to the end of the file or a file-end marker. At a marker the log entry has the included file's `file_name`, and `apply.sh` prints the problem line with it.
- **Only blanks or comments after its `end;`, at the end of a file or at a file-end marker**: the block is not run and is reported as the `INCOMPLETE` `WARNING` from #91; `success` stays true and the deployment goes on.
- **A `.` line** on its own (outside a string or comment) ends the buffer without running it, as in SQL*Plus. What it ends is reported like the end of a file: an `INCOMPLETE` `WARNING` that says it was ended by a `.` line, or the `BLOCK_OVERRUN` `ERROR` if a block had taken in code.

An `ERROR` and not a `WARNING` for a block that took in code, because the code it took in (often a whole rest of the file) is silently not run, and SQL*Plus fails on it too; the INCOMPLETE `WARNING` stays for the harmless case of a lone block a REST-only project left without its `/`. REST-only projects that left out the `/` after blocks have to add it: a breaking change for 4.0.0.

Known gaps, accepted:

- In SQL*Plus a `/` line after a `.` line runs the buffer; in rest_compile the `.` line has discarded it and that `/` runs nothing.
- When the `/` line that ends an overrun block is in an `@`/`@@`-included file, the `ERROR` names the file sent, not the included file: the file-end marker comes after that `/` line, and it ends a file but does not mark where it begins.
- rest_compile finds the block's outermost `end;` by counting `begin`, `declare` and local subprograms against `end`s, leaving out `end if`/`end loop`/`end case` and the `end` of a `case` expression; it does not parse PL/SQL. A block that this count closes too early (for example a local subprogram whose `is` is not on the line of its `procedure`/`function` header) makes the lines after that `end;` count as taken in, and so gives a false `ERROR`; the `/` line after the block does not help there. Before #103 the same miscount ran a fragment of the block.
