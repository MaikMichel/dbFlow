# Changelog

## [4.0.0 - unreleased]
- Breaking: A deployment now stops on real errors, not on compile errors (docs/adr/0004). A failing schema clearing (CLEAR_SCHEMA_ON_INIT=YES), a failing install file or hook file, and any rest_compile response other than `success:true` (/compile, /impapp) abort the deployment with a non-zero exit and record it as failure, in SQLNET and REST mode. Before, these were logged and the deployment went on. An object created with compilation errors (ORA-24344) stays a warning: its problems are printed, also in REST mode, and the deployment goes on. Pipelines that went green despite errors can now go red; check: the FLASHBACK ARCHIVE ADMINISTER privilege for schemas with flashback-archived tables (see `scripts/setup/users/02_grants.sql`), and AQ queue tables, which schema clearing can't drop (ORA-24005): drop them by hand before an init. Install files now use `WHENEVER SQLERROR EXIT FAILURE` (SQL.SQLCODE lost ORA numbers that are a multiple of 256, e.g. ORA-01536). SQL hook files (`.hooks/pre|post/*.sql`) now run with `WHENEVER SQLERROR EXIT FAILURE` in SQLNET mode, like REST mode with a `success:false` response: a failing hook stops the deployment, also when it is not the last hook in its folder (before, only the last hook's result counted, and in SQLNET a SQL error in a hook was ignored). A hook that should go on after an error must set `WHENEVER SQLERROR CONTINUE` itself #73
- New: CI mode: when `DBFLOW_JENKINS` is set or there is no terminal, no script waits for input. A missing password or `DB_ADMIN_USER` stops the run naming the variable, `apply.sh -s` stops before deploying, `REMIND_ME` warns and continues, `release.sh` moves an existing tag, an already installed setup feature is kept with a warning. `apply.sh --init` no longer asks for confirmation when there is no terminal (clearing still needs `CLEAR_SCHEMA_ON_INIT=YES`). `build.sh` still skips the push to a git depot only when `DBFLOW_JENKINS` is set, and now prints an info line when it does #52
- New: Environment variables override `apply.env` (docs/adr/0002). Every variable in the environment when a script starts wins over the same variable in `apply.env`, even when it is empty, so an exported `DB_APP_PWD` survives a blank `DB_APP_PWD=` line. `build.env` is not affected. Each run prints the names (never the values) of the variables taken from the environment, e.g. `DB_TNS, DB_APP_PWD <- environment`. Passwords from the environment are never written back to `apply.env`. The rule also covers the setup feature scripts started by `setup.sh` (they reuse the environment recorded by `setup.sh`, so the line is printed once) and `scripts/setup/rest_compile/test_endpoints.sh` when it finds an `apply.env`. Scripts now load `build.env` and `apply.env` through `load_project_env` in `lib.sh`; `build.env` is still sourced without errexit, and `DEBUG` set there still enables xtrace. The `install_*.sh` feature scripts now skip a missing `build.env` instead of failing #53
- Fix: `apply.sh` no longer asks for `DB_APP_PWD` (or stops for it in CI mode) when every schema being deployed has its own `DBFLOW_<schema>_PWD`, since no connection uses `DB_APP_PWD` then. A folder with a number prefix (`1_hr`) is matched to `DBFLOW_hr_PWD`, as in `get_connect_string` #54
- Fix: `setup.sh --generate <name> --wizard` (no wizard, answers from `wiz_*` variables) uses the name given with `--generate` instead of `wiz_project_name` and respects `--envonly`; without an exported `env_only=NO` it used to create no directories and still exit 0. All `wiz_*` variables and modes are checked before the first file is written: a missing variable (named in the error), an unknown or empty project mode, an unknown connection mode, or REST with MULTI/FLEX exits 1 and writes nothing. `wiz_conn_mode` defaults to `SQLNET`, `wiz_project_mode` also takes `SINGLE`, `MULTI` or `FLEX`, `wiz_chl_schema` gets the wizard's default. Every `wiz_*` variable is documented in docs/setup.md #55
- Upd: File order is the same on every machine (docs/adr/0003). Scripts no longer force `LANG=de_DE.utf8`; they keep your `LANG` and always set `LC_COLLATE=C`, so files are sorted in byte order (uppercase before `_` before lowercase); schema and REST folders are sorted ignoring case, so there `_` comes after all letters. `LC_ALL` is unset, as it would override `LC_COLLATE`; its value becomes `LANG` only when `LANG` is not set, without either `LANG` defaults to `C.UTF-8`. On Linux machines with the `de_DE` locale installed, the order in which files are built and deployed can change once, e.g. for files that differ only in case or in `_` vs. letters: check the order of your install files after upgrading #56
- Fix: Passwords are written to `apply.env` as one base64 line, also with GNU base64, which wraps after 76 characters: passwords longer than about 56 characters used to stay in plain text (`validate_passes`) or got a multi-line value (`setup.sh` wizard). A password whose base64 contains `/` or `+` is written back too. Values written by older versions still decode #56
- Fix: When writing a password back to `apply.env` fails, `apply.env` stays as it is, no `apply.env.tmp` is left behind, and the run goes on with a warning instead of stopping #93
- Fix: Files rewritten with `sed` (redo file and stage cleanup in `apply.sh`, the changelog target in `genchlog.sh`, schema and workspace files in `setup.sh`) go through `rewrite_file` in `lib.sh`: when `sed` fails, the file stays as it is, no `*.tmp` is left behind and the script stops non-zero (before, it went on with the `*.tmp` lying around). `setup.sh` names the rejected name and the allowed characters (a letter, then letters, digits or `_`) for `--generate`, `--add_workspace` and `--add_schema`, and `--add_workspace` now also rejects a `./apex` schema folder whose name has other characters, such as `/`, `&` or `\`, before it writes anything; before, it created workspace files with a wrong schema name #98
- Fix: Setting APEX apps unavailable and REST modules unpublished at the start of a deployment, and publishing the REST modules at its end, now stop the deployment on a SQL error (failure line, exit 1, recorded as failure), in SQLNET and REST mode. Before, a SQLNET error was ignored, and in REST mode the run stopped without a failure line or a failure record. Setting the apps available again at the end only logs a failure line and the deployment goes on. A missing workspace, app or REST module is still only reported (docs/adr/0004) #89
- Fix: In REST mode, `create or replace view`, `synonym` and every other `create or replace` that is not a PL/SQL unit now ends at its `;`, like in SQL*Plus. Before, such a statement without a following `/` line was silently not run, and the response still said `success:true`. PL/SQL units (package, package body, procedure, function, trigger, type, type body, library, Java source, MLE module), with or without `or replace`, and a view with a `WITH FUNCTION`/`WITH PROCEDURE` clause still need the `/` line. A statement that is still open at the end of a file is not run, as in SQL*Plus, but reported as a `WARNING` (statement type `INCOMPLETE`, printed by `apply.sh` without an ORA code) and counted in `warning_count`; the response stays `success:true` #91
- Fix: In REST mode, every file pulled in with `@`/`@@` now ends on its own, as in SQL*Plus. `apply.sh` puts a file-end marker line (`-- dbflow:end-of-file <file>`, a SQL comment) after the text of each file it expands into the payload, and rest_compile ends the file there: a statement still open at the end of an included file is not run and is reported as the `INCOMPLETE` `WARNING` naming that file (its log entry has a `file_name`, and `apply.sh` prints the problem line with that file instead of the file sent), and the next file starts with an empty buffer. File names in the payload and in REST log lines are now relative to the project root also when the project is reached through a symlink. Before, the open text ran into the next file and could break its first statement. A last line without a line break is no longer dropped from the payload. An older rest_compile ignores the marker and payloads without it (dbFlux) work as before, so `api_level` stays the same #102
- Breaking: In REST mode, an anonymous PL/SQL block (a statement starting with `begin`, `declare` or a `<<label>>`) now runs only at its `/` line, like in SQL*Plus (docs/adr/0004). Before, rest_compile ran it at the `;` after `end` even without a `/` line. As in the SQL*Plus buffer, a block without `/` takes in the lines after its `end;` up to the next `/` line. If it took in any code (a `create`, an `insert`, ...), the deployment stops with an `ERROR` (statement type `BLOCK_OVERRUN`, `success:false`) that names the file and the first lines it took in: at a later `/` line the buffer runs as in SQL*Plus and fails to parse, so none of it runs, and the error adds the database error; at the end of the file or of an `@`/`@@`-included file (then the problem line names that file) it is not run. Only a block followed by nothing but blanks or comments at the end of a file, or of an included file, is reported as the `INCOMPLETE` `WARNING` and the response stays `success:true`. A `.` line on its own now ends the buffer without running it, as in SQL*Plus, and is reported the same way (`WARNING`, or the `ERROR` if a block took in code). REST-only projects that left out the `/` after anonymous blocks must add it; files that also run in SQLNET mode already have it. `exec`/`execute` lines still run without a `/`. Known gaps: a `/` after a `.` line runs nothing (SQL*Plus runs the buffer), and an `ERROR` for a block ended by a `/` line inside an included file names the file sent #103
- Fix: Running `setup.sh --apply` (with or without `--wizard`) again keeps the `apply.env` values the wizard does not ask for: `APP_OFFSET` (was reset to `0`), `TEAMS_WEBHOOK_URL`, `VAR_LIST`, and in REST mode `REST_PROXY` and `REST_CLIENT_TOKEN` (the client token was lost, so the next REST deployment failed). Each keeps its value from `apply.env` or the environment, except `REST_CLIENT_TOKEN`: a secret, it is kept from `apply.env` or given as the new `wiz_rest_client_token`, and a token from the environment is never written. `REST_CLIENT_TOKEN` and `VAR_LIST` are written as assignments when they have a value. Switching from REST to SQLNET still leaves out the `REST_*` lines. Your own single-line variables in `apply.env` are kept as they are, under `# Kept from the previous apply.env`; values spanning several lines and your own comment lines are not. Variables older versions wrote and nothing reads any more (`REST_APP_ID_MAP`, `DO_NOT_CLEAR_SCHEMA_ON_INIT`, `DB_PASSWORD`, `DB_ADMINUSER`, `USE_PROXY`, `APEX_USER`) are dropped. New `wiz_app_offset` sets `APP_OFFSET` for `--wizard` (default: the current value, else `0`) #110
- Fix: Running `setup.sh --apply` (with or without `--wizard`) again keeps the stored `DB_APP_PWD` and `DB_ADMIN_PWD` instead of writing them empty, as long as their user (`DB_APP_USER`, `DB_ADMIN_USER`, case ignored) stays the same. A blank answer to the password question (which then says `leave blank to keep the stored password`) or an unset or empty `wiz_db_app_pwd` / `wiz_db_admin_pwd` keeps the stored line, still encoded; a new password replaces it. A stored password or `REST_CLIENT_TOKEN` that refers to a variable (`DB_APP_PWD=${CI_SECRET}`) stays a reference, and no dbFlow script writes it back encoded, so a secret from the environment never ends up in `apply.env`. A password from the environment is never written to `apply.env`, also when generating it (docs/adr/0002, amended). Switching to REST drops both passwords #112
- Fix: Tables tracked by a flashback archive are dropped during schema clearing; without the FLASHBACK ARCHIVE ADMINISTER privilege clearing fails with ORA-20000 naming it #34
- Breaking: `build.env` and `apply.env` may only assign values to variables (docs/adr/0008). Every dbFlow script that loads them (`apply.sh`, also for the `build.env` of the artifact, `build.sh`, `setup.sh`, `exec-sql.sh`, `release.sh`, `genchlog.sh`, the setup feature scripts, ...) checks them first and stops with an error naming the file, the line number and the line when one holds anything else. Allowed lines: blank lines and comments (also indented), `NAME=value` or `export NAME=value` (also indented, optionally followed by ` # comment`), and a one-line bash array `NAME=( word "quoted word" )`. A value is, on one line, unquoted without spaces, `'single quoted'` or `"double quoted"`, and may refer to variables (`$NAME`, `${NAME}`), so `APP_SCHEMA=${PROJECT}_app` and `MY_SCHEMAS=( $DATA_SCHEMA $LOGIC_SCHEMA $APP_SCHEMA )` keep working. Rejected: command substitution (`$(…)`, backticks), the old arithmetic `$[…]` (`B=$[Y]`, `B="$[Y]"`, `B=$[1+2]`, `A=( $[Y] )`, `B=${A:-$[Y]}`: bash evaluates it as arithmetic, which runs a `$(…)` hidden in the value of `Y`; write the value itself, such as `B=3`, or `\$[Y]` or `'$[Y]'` for the text; `$$` is the process id, so `$$[…]` and `$${…}` are followed by literal text and allowed, which loosens the #116 rule for `$${X[Y]}`, `$${!Y}` and `$${X:Y}`), parameter transformations (`${NAME@P}` and the other `${…@…}` operators), references whose array index, substring offset or substring length is not a plain number (`${X[Y]}`, `${X[$Y]}`, `${X[i+1]}`, `${X:Y}`, `${X:0:Y}`: bash evaluates these as arithmetic, which runs a `$(…)` hidden in the value of `Y`; write a plain number instead, such as `${X[0]}`, `${X:1}` or `${X:0:3}`, and a negative offset in double quotes, such as `"${X: -1}"` or `"${X:(-1)}"`; `${X[@]}` and `${X[*]}` stay allowed), indirect references (`${!Y}`, `"${!Y}"`, `${!Y:-x}`: bash expands the reference held in the value of `Y`, which runs a `$(…)` hidden there, as in `X[$(…)]`; write the name itself instead; the keys of an array, `${!X[@]}` and `${!X[*]}`, stay allowed), array elements whose explicit index is not a plain number of digits (`A=( [Y]=v )`, `A=( [$Y]=v )`, `A=( [i+1]=v )`, `A=( ["k"]=v )`, `A=( []=v )`, `A=( [-1]=v )`: bash evaluates the index as arithmetic, which runs a `$(…)` hidden in the value of `Y`; write a plain number of digits without a sign, such as `A=( [0]=v [1]+=w )`, now also before a quoted value, `A=( [12]="x" )`, or leave out the index; a word in which the `]` closing the leading `[` is not directly followed by `=` or `+=`, such as `[1]]=v` or `[1][Y]=v`, is no index and stays allowed), `;`, `&&`, `||`, `|`, redirects, `if`/`case`/function blocks, other commands, and values spanning several lines (also a password an older version wrote wrapped after 76 characters: join its lines). A value that mixes quoting is rejected too, such as `A="${PROJECT}"_app`, `A="a"'b'` or `A=$'…'`: quote the whole value once instead (`A="${PROJECT}_app"`, `A="ab"`). Rewrite a value that needs logic: write the full path instead of `$(pwd)/…` or `$(…)`, put a value that depends on `STAGE` into the `apply.env` of that instance instead of an `if`, or export it from your pipeline (environment overrides, docs/adr/0002). dbFlux, which reads both files as plain `KEY=value`, now sees the same lines (it does not expand `${PROJECT}` or arrays). Re-running `setup.sh --apply` keeps every own assignment of `apply.env` as it is, also indented ones and one-line arrays #114 #116 #117 #119
- Fix: In FLEX mode, `build.sh` builds the schema folders below `db/` again: since `load_project_env` (#53) the schemas were determined before `build.env` was loaded, so `build.sh` built "Schemas: ()" and the artifact had no `init_<schema>_<version>.sql`/`patch_<schema>_<version>.sql`. `load_project_env` now determines the schemas after loading `build.env`; `SCHEMAS` is always determined by dbFlow (from `db/` in FLEX, from `DATA_SCHEMA`, `LOGIC_SCHEMA` and `APP_SCHEMA` otherwise), so a `SCHEMAS` line in `build.env` no longer counts. After extracting, `apply.sh` loads the artifact's `build.env` like the project's one: `apply.env` and the environment overrides again win over it (docs/adr/0002). Before, it was sourced on its own after `apply.env`, so a variable set in both took the value from `build.env` #107
- Breaking: `apply.sh` now fails (exit 1, recorded as failure) when the artifact has a schema folder `db/<schema>` but no `<mode>_<schema>_<version>.sql` in it (`init_…` or `patch_…`). Before, it deployed nothing for that schema and reported success. It checks this right after extracting the artifact, before it changes anything on the target (removing dropped files, setting apps offline, schema clearing, hooks). An artifact without any `db/<schema>` folder (APEX/REST only, a patch without db changes, `--onefile`) deploys as before; with `--noextract` nothing is checked. An artifact built by an affected FLEX `build.sh` (see the fix above) must be built again #107
- New: Docker test harness `tests/run.sh <case> | --smoke | --all | <case>,<case>` (see tests/README.md): one compose project of the paired test images (`tests/compose.yml`, services `db`, `ords`, `runner`), one `tests/cases/<case>.env` per test case (SINGLE, MULTI and FLEX x SQLNET x sqlplus/sql, and the two SINGLE x REST cases, skipped until #71). Every case generates its own project with `setup.sh -g <name> -w`, installs it, deploys fixture v1 with an init and v2 with a patch, checks that `apply.sh --init` without `CLEAR_SCHEMA_ON_INIT` fails with ORA-00955 on the filled schemas and succeeds with `CLEAR_SCHEMA_ON_INIT=YES`; single-sqlnet-sqlplus also runs `release.sh`. A step fails on a wrong exit code or any `ORA-`/`PLS-`/`SP2-` in its output or in a log it wrote (`tests/lib/assert.sh`), and on failure the project, the dbFlow logs, the step logs and the compose logs land in `tests/out/<case>/`. Needs only Docker and bash (also macOS's bash 3.2). The deployed content is the fixture of #65 #70
- New: The Docker test harness deploys a real fixture (`tests/fixtures/v1`, `v2`, see GLOSSARY.md: Fixture). Each version is written once for the data, logic and app parts with the tokens `__DATA__`, `__LOGIC__`, `__APP__`, `__WS__` and `__APPID__`, and `tests/lib/fixture.sh` renders it into the case's SINGLE, MULTI or FLEX layout as a full snapshot of `db/`, `apex/` and `rest/` (grants between parts that share a schema are left out). v1 has a table with sequence, primary key, index and seed rows, a package and views, a split APEX export with a page calling the package, and the REST module `items` with role and privilege; v2 changes them through `tables_ddl`, a check constraint, a new table, `ddl/patch/post` and `dml/patch/post`. After every deployment the version's `checks.sql` runs as the app schema, connected like dbFlow (ADR 0007), with only `user_*`/`all_*`/`apex_*`/`user_ords_*` views and no special privileges. The patch's apply log must show the facts of `tests/fixtures/v2/patch_log.expect` (`tables/t_item.sql` skipped, `tables_ddl/t_item.1.sql` before `t_item.2.sql`, `t_tag.1.sql` left out), and step 4 must fail with ORA-00955 raised by `tables/t_item.sql`. Test case files no longer have `SCHEMAS` (the schemas follow from `PROJECT_MODE`), their `APP_ID`s moved to 17001-17008 (APEX reserves 3000-8999), and step 1 REST-enables the app schema. docs/concept.md now says that numbered `tables_ddl` files sort as text, so pad their numbers with zeros past 9 (`t_item.01.sql` ... `t_item.10.sql`) #65
- Fix: The `setup.sh` wizard no longer offers an `APP_ID_MAP` built from the `apex/f*` folders (`100:100,...`). Accepting that default wrote an identity map to `apply.env`, which did nothing but make `apply.sh` ignore `APP_OFFSET`. The default is now the `APP_ID_MAP` already set in `apply.env` or the environment, which is kept; without one, the commented example is written, also with `setup.sh -a -w` #64
- Fix: The REST install scripts (`install.sql`, `install_no_oauth.sql`) build `REST_SQL_URL` and `REST_OAUTH_TOKEN_URL` from the ORDS alias of the schema (`user_ords_schemas.pattern`) instead of the workspace name. Run outside APEX (SQLcl, SQL*Plus), where there is no instance URL, they print the URLs with the placeholder host `https://<ords-host>/ords/` and a note to replace it, instead of a URL without scheme and host; from APEX SQL Workshop the real instance URL is printed as before #122
- Breaking: The REST install scripts now end with an error when the schema is not REST-enabled, instead of printing URLs that cannot work. REST-enable the schema (`ords.enable_schema`) before installing #122
- Upd: The `setup.sh` wizard asks in REST mode for the ORDS base URL (e.g. `https://oracleapex.com/ords`) and the ORDS alias instead of the full `REST_SQL_URL` and `REST_OAUTH_TOKEN_URL`, and builds both URLs from them. The defaults come from the URLs in `apply.env`; without them the alias defaults to the lowercased REST app schema. An `apply.env` with a `REST_OAUTH_TOKEN_URL` an older wizard wrote without the alias (`https://host/ords/oauth/token`) offers `https://host/ords` as base. `setup.sh -g <name> -w` still takes `wiz_rest_sql_url` and `wiz_rest_oauth_token_url` #122
- Fix: The REST install script `install.sql` creates the OAuth client also when run from SQLcl or SQL*Plus. It passed the APEX user (`v('APP_USER')`) as support email, which is NULL outside APEX, so client creation failed with ORA-01400, and a user name without `@` is rejected by ORDS (ORA-20033). The support email is now the APEX user, or the schema user outside APEX; a value with an `@` is used as is, otherwise it becomes `<user>@<workspace>.invalid` in lowercase, with `-` for `_` in the workspace (`.invalid` is a reserved TLD, nothing is delivered there) #90
- Breaking: The REST client token (`REST_CLIENT_TOKEN`, header `x-dbflow-token`) is a random secret instead of a hash of schema and workspace, which anyone knowing both could compute (docs/adr/0001). Only its SHA-256 hash is stored, in the generated package spec `rest_compile_config`. The install scripts (`install.sql`, `install_no_oauth.sql`) print the token only on the first install; re-running them keeps it and prints a line that it is unchanged. `exec rest_compile.rotate_client_token`, from SQL only, creates a new token and prints it, and the old one stops working. Every request now needs the token, also when `rest_compile_config` is missing (before, a missing workspace switched the check off). After a rotation, retry a request that fails with ORA-04068 once #58
- Breaking: REST mode needs rest_compile `api_level` 4 (docs/adr/0005). rest_compile is now version `4.0.0` (`c_version` names the dbFlow release that last changed rest_compile) and reports `api_level` 4; the level only goes up, and a client accepts any level at or above its minimum. Before its first REST request `apply.sh` asks `GET compile` once, with the same credentials as every other endpoint, and stops with exit 2 before deploying anything, also in CI mode: with an upgrade hint when the target reports a lower level (or none), with a credentials hint on HTTP 401/403. Upgrade each REST target: update the dbFlow submodule, run `.dbFlow/setup.sh --refresh-rest-setup` and run the refreshed install script there again. `test_endpoints.sh` checks `api_level >= 4`. rest_compile's `readme.md` has a new "Client contract" section (meaning of the level, current minimum, credentials of each mode, header names, the parameters `impapp` no longer takes, reading 401/403 versus a low level) #59
- New: `setup.sh --generate` copies only the rest_compile install script of the project's mode to `db/_setup/rest_compile/` (`install.sql` with `REST_USES_OAUTH=TRUE`, `install_no_oauth.sql` with `FALSE`), plus `readme.md`, and the REST hints name that script. The new `setup.sh --refresh-rest-setup` rewrites that copy from the submodule and removes the other mode's script, so it also picks up a later change of `REST_USES_OAUTH`. In REST mode `apply.sh` warns, naming the command, when the copy's `c_version` differs from the submodule's or the copy is the other mode's script; it never rewrites the copy (docs/setup.md) #59

## [3.3.2 - 2025-06-22]
- Fix: Looking for folder changes after extracting the tarball #30

## [3.3.1 - 2025-03-10]
- Fix: Remove first line in apply.env when obfuscating DB_APP_PWD

## [3.3.0 - 2025-03-09]
- New: Added mkdocs.sh to serve and modify documentation with docker
- New: Added test_webhook.sh to check if webhook request is working
- New: Added list.sh to list git logs after last merge on target-branch
- Upd: folder constraints/uniques will be executed directly after constraints/primaries
- Upd: during init, folder dml/base is executed prio to dml/init
- Upd: Source build.env after tar was unpacked
- Upd: Set target dbFlow insice instance to the same branch when running build tests in release.sh
- Fix: Fixed some issues concerning MacOS and sed
- Fix: Fixed some issues when generating changelogs

## [3.2.0 - 2024-09-13]
- New: Usage ov environment vars in global hooks
- Upd: Some small improvements

## [3.1.0 - 2024-08-21]
- New: Implement ReleaseNotes as TemplateFolder
- New: Add ability to have custom passwords for db/schemas to connect as schema owner
- New: Force release.sh to merge with stratie to theirs
- New: Only add version tag, when not exits
- Fix: many typos
- New: Add `current` as option to version in release.sh
- Upd: refresh tutorial to reflect current changes

## [3.0.0 - 2024-06-30]
- New: When using release.sh you can set version to: major, minor or patch. dbFlow will calcualte the right version number for you
- New: During deployment, translated Applications are se offline too.
- New: Logs will be written to a new Environment var: LOG_PATH. From now on, the depot is not responsible for storing log data. So, when using LOG_PATH inside instance directories, logs should be written to ./${LOG_PATH}. And here (instance directory) it is ok to commit the files as well. This will keep a nice install log history.
- Fix: Setting Applications online occurs only to untouched Applications.
- New: When creating deployments and depot path is a git directory as well, the actual artefact is pushed to the remote too. So you can have a Jenkins or something like that listening to pushed on your depot repository.
- New: The version will be a tag in the target branch and will the tag will be moved to the master/main branch as well.
- New: The jobs folder will be executed after the dml folder and it's childs. So, you can consume data in the job files you have used in dml scripts before.
- New: The version of bash is written to the output.
- New: When a table file is marked as new in the target branch by git, it is executed allthough there could be table_ddl files, which alters the same table. This is new and in important change. So when releasing often to a test or uat branch and later just to a master/main branch, then new tables will be created by running just the create-table-script. Not the 10 changes which were created and deployed during the last sprints. See documentation for more infos.
- New: You have an option to use the old behavior (--forceddl)
- New: Now object-hooks will always be executed. Weather there were objects in the specific file or not.
- New: Environment Var: `REMIND_ME` When this var is set, it will be prompted, when building a deployment, just for you to remind you on something specific.
- Fix: Many small improvements


## [2.6.0 - 2024-02-15]
New: Input new  version for tagging when on main or master and no pipeline is running
New: Changes to depot are always pushed, when not in Pipeline
New: Enablement occurs explizit only on untouched applictaions
New: All Logs and Artifacts are written to log_path. No changes on apply to depot
New: Support translated Apps during deployment
New: validate tag existence and calculate next version by version label
Fix: echo out instead of printf when writing changelog

## [2.5.0 - 2024-01-23]
- New: During patch, scan explicitly for a subfolder
       inside `tables/tables_ddl` with the name of the target-branch
       This is when fixing a create table script in a release
       which was not released on production yet

## [2.4.0 - 2023-11-17]
- New: Add flag -a/--apply to build.sh
- New: Old flag -a/--shipall is renamed to -t/--transferall
- Fix: Missing privileges on sh files after copyto target
- Fix: Logpath is added to .gitignore
- Some fixes

## [2.3.0 - 2023-08-18]
- New: Create readme.md when generating project
- New: apply.sh can now run a stepwise installation using flag --stepwise
- New: setup.sh --apply will only generate apply.env file
- New: added new env var LOG_PATH which defines an additional path to write the logs to
- New: packages or types are grouped by Specifications, Bodies, SQL-Files
- Fix: Synonyms will be dropped in init mode as well

## [2.2.0 - 2023-07-01]
- New: Install APEX Apps to ID of folder, not to original

## [2.1.0 - 2023-06-11]
- New: Schema-Hooks with suffic ".table.sql" are now called for each touched table
- Some fixes

## [2.0.0 - 2023-05-23]
- Fix: some vars to reference as quoted content
- Fix: reading user input with -r option
- Fix: Interpretation when nothing to greo in redolog
- Fix: Changelog with start/end options, rather then with tags found
- Refactored: writing build.env and apply.env
- Refactored: path array to lib.sh
- Refactored: color codes
- Refactored: export schema functionality removed > this is part of dbFlux
- Refactored: parameter parsing should now be consistant in all scripts
- New: Add gentest.sh to put insert scripts in folders to validate execution
- New: create_00_workspace.sql will now remove it before creating
- New: Parameters passed to scripts are now alway options,
       no commands or arguments without options.
       **This will break your existing scripts!**
- New: Validate dbFlow version artifact was build to match version it is applied with
- New: Ask user to proceed on init mode when no DBFLOW_JENKINS var is set
- New: Seperate wizard from generation so project can be setup by environment vars

## [1.0.0 - 2022-09-13]
- Add Obfuscate passwords in apply.env
- Tuned logging peformance
- Add copyto command to setup.sg to generate an instance directory
- Add parameter -e to generate command, to generate env files olnly
- Remove export feature. This is now part of dbFlux
- Remove ansi2html because on Mac it's not working out of the box
- Some small improvements

## [0.10.0 - 2022-08-22]
- Add TEAMS_WEBHOOK_URL to post to on success
- Fixed some small bugs
- Add option -a / --apply to direct run apply after build
- Add option to redo a certain patch with the old logfile as starting point
- Add option to generate and process changelog


## [0.9.0 - 2022-01-17]
> Breaking Changes
- `build.sh` and `apply.sh` must be called with **named** arguments / options. No more use of positional arguments!
- `build.sh`  supports flag `-k` to keep folder inside depot
- `build.sh`  supports flag `-a` to ship all files and folders whether they are touched or not, but only touched files will be installed
- some small bugs are now fixed as well