# How to deploy { #deployment }

A deployment has two steps:

1. **build**: `build.sh` packs the files of a release into an artifact and puts it into the [depot](concept.md#depot).
2. **apply**: `apply.sh` gets the artifact from the depot and runs it on the target database.

```bash
# in the project, on the branch of the target
.dbFlow/build.sh --patch --version 1.1.0

# in the instance directory of the target
.dbFlow/apply.sh --patch --version 1.1.0
```

A third script, [`release.sh`](#release), does the merge, the build and the tag in one go.

![Artifacts go from the branches into the depot and from there to the instances](images/depot_and_flow.svg)

New here? [Init and patch](concept.md#2-phase-deployment) explains the two kinds of deployment.

## build { #build }

`build.sh` always builds from the branch you are on. The version is your choice, we recommend [semantic versioning](https://semver.org/).

### Build an init release { #init }

```bash
.dbFlow/build.sh --init --version 1.0.0
```

An init release contains all files of the project, except the ones in `ddl/patch`, `dml/patch` and `tables/tables_ddl`. They run in [this order](concept.md#init).

<span id="additional-arguments-in-init-mode"></span>

### Build a patch { #patch }

```bash
.dbFlow/build.sh --patch --version 1.1.0
```

A patch contains only the files that changed between two commits. They run in [this order](concept.md#patch). Without further options, these are the commits before and after your last merge. That fits the usual way, where you merge into the branch of the target and build there:

```bash
git checkout test
git pull
git merge develop
.dbFlow/build.sh --patch --version 1.2.0
```

You can also name the two commits, as a hash or a tag. The start must be older than the end:

```bash
.dbFlow/build.sh --patch --version 1.2.0 --start 1.1.0
.dbFlow/build.sh --patch --version 1.3.0 --start 71563f65 --end ba12010a
```

**Check first what a patch would contain.** This builds nothing:

```bash
.dbFlow/build.sh --patch --version 1.2.0 --start 1.1.0 --listfiles
```

### All options of build.sh { #additional-arguments-in-patch-mode }

| Option | For | What it does |
|---|---|---|
| `-v`, `--version <label>` | both | the version of the release. Required |
| `-s`, `--start <hash or tag>` | patch | the older commit, by default `ORIG_HEAD`, the state before the last merge |
| `-e`, `--end <hash or tag>` | patch | the newer commit, by default `HEAD` |
| `-c`, `--cached` | patch | takes the staged files (`git add`) instead of two commits, to try changes on your own database before you commit them. Not together with `--start` or `--end` |
| `-l`, `--listfiles` | patch | only lists the files |
| `-a`, `--apply` | both | applies the release to the current environment right after the build |
| `-f`, `--forceddl` | patch | runs the scripts in `tables_ddl` also for new tables, see [below](#option-forceddl) |
| `-t`, `--transferall` | patch | puts all files into the artifact. In the database, still only the changed ones are run |
| `-k`, `--keepfolder` | both | keeps the unpacked artifact in the depot, so that you can look at the generated scripts |
| `-o`, `--onefile` | both | writes all files into the install scripts, for someone who runs them by hand with SQL*Plus or SQLcl. `apply.sh` cannot deploy such an artifact, so it cannot be combined with `--apply` |

On `master` or `main`, `build.sh` asks whether to commit and push the version and tag it `V<version>`. Answer `N` if you want to do that yourself. In [CI mode](#ci-mode) it does not ask and does not tag.

### Scripts for one stage only { #repair }

Sometimes one database needs a script that no other one needs, for example to clean up after a failed release. Put it into one of these folders, with the name of the branch at the end:

```
db/demo/ddl/patch/pre_test/010_drop_leftover_table.sql
db/demo/dml/patch/pre_test/020_fix_wrong_rows.sql
```

These two run only in patches built on the branch `test`.

### New tables and forceddl { #option-forceddl }

For every table in a patch, dbFlow checks whether its `create table` script was added between the two commits:

- **New table:** the `create table` script runs, and its scripts in `tables_ddl` are ignored.
- **Known table:** its changed scripts in `tables_ddl` run, and the `create table` script is skipped.

So the same table can be changed several times on `test`, while production later gets it in one step with its final structure. With `--forceddl`, the scripts in `tables_ddl` run for new tables too, and the `create table` script is skipped.

!!! warning "Do not forget the alter script"

    If you change only the `create table` script of a known table, there is nothing to skip it for. The patch runs it, and the deployment stops with ORA-00955, because the table already exists.

### Leaving out folders { #excluding-paths }

Two lists in `build.env` leave out folders of all schemas. Each entry is a path below `db/<schema>/`:

```bash
# never ship the unit test packages
EXCLUDE_SCAN_DB_PATHES=( tests/packages )
```

| Variable | Effect |
|---|---|
| `EXCLUDE_SCAN_DB_PATHES` | `build.sh` skips the folder, its files are not installed. An entry must name a folder of the [order lists](concept.md#init) exactly |
| `EXCLUDE_EXEC_DB_PATHES` | The files are in the artifact, but `apply.sh` does not run them. An entry also covers everything below the folder |

`apply.sh` uses the `build.env` from the artifact, so both lists apply to every instance.

## apply { #apply }

`apply.sh` runs in the **instance directory** of a database. Two values in its `apply.env` decide where it gets the artifact:

```bash
DEPOT_PATH=../../_depot   # where the depot is
STAGE=test                # the branch: the subfolder of the depot
```

With these, `apply.sh --patch --version 1.1.0` installs `../../_depot/test/patch_1.1.0.tar.gz`.

### What happens during a deployment { #what-happens }

1. dbFlow unpacks the artifact, checks the connections and the [APEX targets](#apex-import-targets).
2. It deletes files that were removed in the release from the instance directory.
3. APEX applications are set to unavailable, and REST modules are unpublished.
4. An init clears the schemas, if [schema clearing](#schema-clearing) is switched on.
5. Hooks, schemas, applications and REST modules are installed.
6. Changelog and release notes are processed.
7. Applications and REST modules are available again.
8. The logs are moved to `<LOG_PATH>/success/<version>`.

**If an SQL error occurs**, the deployment stops at once with a non-zero exit code, and the logs go to `<LOG_PATH>/failure/<version>`. Objects that are created with compilation errors only cause a warning ([ADR 0004](adr/0004-stop-on-errors-not-on-compile-errors.md)). dbFlow does not undo anything. See [Continue after an error](#continue-after-an-error).

If the instance directory is a Git repository on `master` or `main`, and `STAGE` is neither `develop` nor `build`, a successful deployment is also committed and tagged there.

### Apply an init release { #init_1 }

```bash
.dbFlow/apply.sh --init --version 1.0.0
```

dbFlow asks you to confirm, except in [CI mode](#ci-mode). If a password is missing in `apply.env`, it asks for it at the start.

#### Schema clearing { #schema-clearing }

An init release needs empty schemas. dbFlow can empty them for you, but only if you switch it on:

```bash
# apply.env of an instance that may lose its data
CLEAR_SCHEMA_ON_INIT=YES
```

!!! danger "This deletes all data"

    With `YES` (uppercase), every object in the schemas of the project is dropped at the start of **every** init deployment, tables and data included. In CI mode nobody is asked. Never set it for production.

With any other value, nothing is dropped, and the log says so.

Good to know:

- If the clearing fails, the deployment stops before any file of the release has run.
- **Flashback archive:** dropping a table that is tracked by one needs the privilege FLASHBACK ARCHIVE ADMINISTER. Without it, the clearing stops with ORA-20000 and names the privilege. Either uncomment `grant flashback archive administer` in the script of that schema in `db/_setup/users/`, or let a DBA run `ALTER TABLE ... NO FLASHBACK ARCHIVE` first. It is a powerful privilege, so grant it only where you need it.
- **AQ queue tables** cannot be dropped this way (ORA-24005). Drop them by hand first.
- Objects named `REST_COMPILE`, `REST_COMPILE_CONFIG` and `REST_COMPILE_LOGS` are always kept, because [REST mode](rest-mode.md) needs them.

<span id="additional-arguments-in-init-mode_1"></span>

### Apply a patch { #patch_1 }

```bash
.dbFlow/apply.sh --patch --version 1.1.0
```

A patch expects the previous release in the database.

### Continue after an error { #continue-after-an-error }

When a deployment stops, you have two ways to go on. In both, you give the log of the failed run with `--redolog`, and dbFlow skips the steps that already worked. The failed run prints the exact commands at its end. `--redolog` needs bash 4 or later.

**The database was the problem**, for example a missing grant. Fix it there and run the same artifact again:

```bash
cp _logs/failure/1.1.0/patch_1.1.0.tar.gz .
.dbFlow/apply.sh --patch --version 1.1.0 --redolog _logs/failure/1.1.0/<logfile>
```

**A file was the problem.** Fix it in the project, build the patch again, and apply it with the same `--redolog` option.

If something was installed that has to go, write a script for it and put it into a folder for [this stage only](#repair).

### All options of apply.sh { #additional-arguments-in-patch-mode_1 }

| Option | What it does |
|---|---|
| `-v`, `--version <label>` | the version to install. Required |
| `-n`, `--noextract` | does not get the artifact from the depot, but uses the files that are already unpacked in the instance directory |
| `-r`, `--redolog <logfile>` | continues after an error, see above |
| `-s`, `--stepwise` | asks before each step, see below |

### Step by step { #interactive-execution }

With `--stepwise`, dbFlow asks before each step whether to go on. In [CI mode](#ci-mode) nobody can answer, so `apply.sh` stops with an error before it deploys anything.

### REST mode { #rest-mode }

With `CONN_MODE=REST`, `apply.sh` sends the files over HTTPS instead of using SQL*Plus or SQLcl. The commands stay the same. See [REST mode](rest-mode.md).

## release { #release }

`release.sh` does what you would otherwise do by hand:

1. switch to the target branch
2. merge the source branch
3. build the patch
4. push, and tag the version

```bash
.dbFlow/release.sh --source test --target master --version 1.2.3
```

Then go to the instance directory and apply the patch.

**Before you use it:**

- The target branch must exist and have an upstream, because `release.sh` pushes. If it has none: `git push --set-upstream origin <branch>`.
- **Conflicts are not shown to you.** `release.sh` merges with Git's option `theirs`: where both branches changed the same lines, the source branch wins. Merge a fix made directly on the target branch back into the source branch first.

### The version { #version-identifier }

| `--version` | Result |
|---|---|
| `1.2.3` | exactly this version |
| `major`, `minor`, `patch` | the next version, calculated from the last version tag |
| `current` | the version of the last tag again |

The last three need at least one tag such as `1.0.0`. If the tag already exists on another commit, dbFlow asks whether to move it to the target branch. In [CI mode](#ci-mode) it moves the tag without asking.

### A branch in between { #additional-arguments-for-release }

With a gate branch, the source branch is merged into the gate first, and the gate into the target. Development on the source branch can go on while the release is tested:

```bash
.dbFlow/release.sh --source develop --gate release --target test --version 1.2.3
```

### Release tests (nightly builds) { #release-tests }

With `--build`, nothing is released. `release.sh` builds what you need to test the next release, on a temporary branch (`BUILD_BRANCH` in `build.env`):

1. an init of the target branch, which is what is installed now
2. the patch with the changes of the source branch
3. an init of the new state

```bash
.dbFlow/release.sh --source develop --target master --build --apply ../instances/build
```

`--apply` installs all three one after the other in the given instance directory. If that works, both the patch and a new installation work. Two init deployments run on the same database, so that instance needs `CLEAR_SCHEMA_ON_INIT=YES`.

### All options of release.sh { #options-of-release }

<span id="source-branch"></span><span id="target-branch"></span>

| Option | What it does |
|---|---|
| `-s`, `--source <branch>` | the branch with the changes, by default the current one |
| `-t`, `--target <branch>` | the branch to release to. Required |
| `-g`, `--gate <branch>` | a branch in between |
| `-v`, `--version <label>` | the version. Required, except with `--build` |
| `-b`, `--build` | builds the three artifacts of a release test |
| `-a`, `--apply <folder>` | applies the result in this instance directory |
| `-k`, `--keep` | keeps the unpacked artifacts in the depot |
| `-f`, `--forceddl` | passed on to `build.sh`, see [above](#option-forceddl) |
| `-d`, `--debug` | shows more output |

## Running in CI { #running-in-ci }

The [CI tutorial](tutorial-ci.md) contains a complete workflow for GitHub Actions.

In a pipeline nobody can answer a question, and passwords come from the pipeline, not from a file. A deployment job needs no more than this:

```bash
export DB_APP_PWD="$SECRET_FROM_THE_PIPELINE"
.dbFlow/apply.sh --patch --version 1.2.3
```

### CI mode { #ci-mode }

dbFlow is in **CI mode** when

- the environment variable `DBFLOW_JENKINS` is set to any value, or
- there is no terminal, as in a CI job, in a coding agent or behind a pipe.

It then never waits for input. Each question takes its default or stops the run with an error:

| Situation | Interactive (terminal, no `DBFLOW_JENKINS`) | CI mode |
|---|---|---|
| A password is missing (`DB_APP_PWD`, `DB_ADMIN_PWD`) | asked for | stops, naming the variable to set. Passwords are never read from stdin |
| `apply.sh`: `DB_APP_PWD` is empty, but every schema being deployed has its own `DBFLOW_<schema>_PWD` (MULTI, FLEX, or SINGLE without `DB_APP_USER`) | not asked for | goes on |
| `setup.sh --install` without `DB_ADMIN_USER` | asked for, default `sys` | stops, naming `DB_ADMIN_USER` |
| `setup.sh --install`: a feature (logger, tapi, teplsql, utplsql) is already installed | asks to reinstall | keeps it with a warning (`-f` still reinstalls) |
| `apply.sh -s/--stepwise` | asks before each step | stops during argument parsing, before anything is deployed |
| `apply.sh --init` | asks to confirm | goes on, also without a terminal. Clearing the schemas still needs `CLEAR_SCHEMA_ON_INIT=YES` |
| build and apply dbFlow versions differ | asks to proceed | goes on |
| `REMIND_ME` is set | asks to proceed | prints the reminder as a warning and goes on |
| `release.sh`: the version tag exists on another commit | asks to recreate the tag | moves the tag to the target branch |
| `build.sh` on master/main | asks to commit, tag and push the version | skipped |

!!! note "Pushing to the depot"

    If the depot is a Git repository with a remote, `build.sh` commits and pushes the artifact there. Only `DBFLOW_JENKINS` switches that off, a missing terminal does not.

#### Environment overrides apply.env { #environment-overrides-applyenv }

**A variable in the environment always wins over the same variable in `apply.env`**, even when it is empty ([ADR 0002](adr/0002-environment-overrides-apply-env.md)). So you can keep `apply.env` in the instance directory without passwords and add them in the pipeline.

Each run lists the names of these variables, never their values:

```
DB_TNS, DB_APP_PWD <- environment
```

!!! warning "Look at this line when you work by hand"

    A `DB_TNS` that is still exported in your shell from another project silently changes the target.

Details:

- The rule is only for `apply.env`. Variables from `build.env` always come from the file.
- `export STAGE=` empties the `STAGE` from `apply.env`.
- The line lists only variables that are also in `apply.env`.
- If a line in `apply.env` uses another variable, such as `URL=${DB_TNS}/ords`, it gets the value from the file, not the one from the environment.
- Passwords from the environment are never written to `apply.env`. A password that is in the file in plain text is written back base64 encoded, with a `!` in front. That is not encryption.
- What counts is the environment in which the first dbFlow script started. Scripts it calls, such as the feature scripts of `setup.sh --install`, use the same one.
- [`test_endpoints.sh`](rest-mode.md#installing-rest_compile) follows the same rule.

### Passwords in a pipeline { #passwords-in-a-pipeline }

| Connection | Store as secrets |
|---|---|
| SQL*Net | `DB_APP_PWD`, and `DB_ADMIN_PWD` for `setup.sh --install` |
| REST | `REST_CLIENT_TOKEN`, and `REST_OAUTH_BASIC_B64` in OAuth mode |

In `MULTI` and `FLEX`, you can also give each schema its own password: with `DBFLOW_<schema>_PWD`, dbFlow connects directly as that schema instead of through the proxy user. If all schemas of the deployment have one, `DB_APP_PWD` is not needed. For a folder with a number in front, leave the number out: `db/1_hr` uses `DBFLOW_hr_PWD`. In `SINGLE` these variables are ignored.

### Writing the settings files in a pipeline { #generating-the-env-files-in-a-pipeline }

Export the `wiz_*` variables and run `setup.sh` with `-w`, which switches the wizard off (see [Without the wizard](setup.md#without-wizard)):

```bash
export wiz_project_mode=S wiz_conn_mode=SQLNET wiz_build_branch=build wiz_create_changelogs=N \
       wiz_depot_path=_depot wiz_stage=test wiz_sqlcli=sqlplus wiz_logpath=_log \
       wiz_clear_schema_on_init=NO wiz_db_tns=db:1521/freepdb1 wiz_db_admin_user=sys wiz_db_app_user=demo
.dbFlow/setup.sh -g demo -w --envonly
```

You cannot pipe answers into the wizard. The wizard itself and `setup.sh --add_workspace` need someone at the keyboard.

## APEX import targets { #apex-import-targets }

Often an application gets another workspace, schema or id on the target than in development. You set that in the `apply.env` of the instance. The files in your project stay as they are:

```bash
# import application 1111 as 12120 into another workspace and schema
APEX_WORKSPACE=APEX_DX
DB_APP_USER=WKSP_APEXDX
APP_ID_MAP="1111:12120"
```

If you set nothing, the values come from the project:

| | SQLNET, SINGLE | SQLNET, MULTI and FLEX | REST |
|---|---|---|---|
| Workspace | `APEX_WORKSPACE`, else `WORKSPACE` from `build.env` | `APEX_WORKSPACE`, else `WORKSPACE` (MULTI) or the workspace folder of the application (FLEX) | the workspace of the schema rest_compile is installed in (`REST_WORKSPACE`) |
| Parsing schema | `DB_APP_USER` | the schema of the application's folder, without a number prefix | `REST_APP_SCHEMA` |
| Application id | `APP_ID_MAP`, else the exported id plus `APP_OFFSET` | `APP_ID_MAP`, else the exported id plus `APP_OFFSET` | `APP_ID_MAP`, else the exported id |

**Application ids**

- `APP_ID_MAP` maps each exported id to its id on this instance: `source:target[,source:target]`. If it is set, it must contain every application of the release, and `APP_OFFSET` is ignored.
- `APP_OFFSET` is added to every exported id. Use it for several copies of an application on one instance.
- The alias of the application is kept if it is free on the instance.

**The check before the import**

Over SQL*Net, `apply.sh` checks before it changes anything that each workspace exists and that the parsing schema is assigned to it. If not, it stops with exit code 2. Correct `apply.env` and run the same release again with `--noextract`, because the artifact is already unpacked. `version.md` gets no entry in this case. The application itself does not have to exist yet, and only the applications of the release are checked.

In REST mode, applications always go into the workspace and schema that rest_compile is installed in (see [What a REST deployment does](rest-mode.md#what-a-rest-deployment-does)).
