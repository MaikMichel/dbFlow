# Deployment

As already described in the [concept] dbFlow knows two types of releases. One is the initial release, which imports the complete product against empty schemas or clears them first, and the other is the patch release, which determines the delta of two commit levels and applies it on top to an existing installation.

   [concept]: concept.md#2-phase-deployment

![](images/depot_and_flow.png)


A deployment can be divided into two steps. In the first step, the artifact is built. This is done by the script `.dbFlow/build.sh`. In the second step the artifact is applied to the target environment. This is done by calling the script `.dbFlow/apply.sh.`

- Step 1: **build** - This is where the artifact is created.
- Step 2: **apply** - This is where the artifact is deployed to the respective target environment.

!!! danger "Warning"

    Remember, an init deployment with `CLEAR_SCHEMA_ON_INIT=YES` clears the target schemas at the beginning. All objects will be dropped! See [Schema clearing](#schema-clearing).


## build

The build.sh script is used to create the so-called build file or artifact. This is used to create the actual release based on the state of the files in the directory tree / Git repo.
As with any dbFlow script, you can display the possible parameters by omitting the parameters or explicitly with the ``--help`` parameter.

The build.sh script creates a tar ball with all relevant files and stores it in the depot. The location of the depot is determined in the file apply.env.


### init

Example: `.dbFlow/build.sh --init --version 1.0.0`

In an **init**ial release, all files from the database directories are determined and imported in a specific order.

By using the flag ``-i/--init`` an **init**ial release is created. Additionally you need the target version of the release. With the flag ``-v/--version`` you name the version of the release.
The files from the directories ``\*/[ddl|dml]/patch/\*`` and ``\*/tables/tables_ddl`` are ignored.
The release itself is created from the current branch. If you want to create a release from another branch, you have to switch there with Git first.


!!! info "Order of the directories"

    | Num    | Folder                 | Num | Folder              | Num | Folder         |
    |--------|------------------------|-----|---------------------|-----|----------------|
    |   1    | .hooks/pre             |  11 | contexts            | 21  | ddl/init       |
    |   2    | sequences              |  12 | policies            | 22  | dml/init       |
    |   3    | tables                 |  13 | sources/types       | 23  | dml/base       |
    |   4    | indexes/primaries      |  14 | sources/packages    | 24  | jobs           |
    |   5    | indexes/uniques        |  15 | sources/functions   | 25  | .hooks/post    |
    |   6    | indexes/defaults       |  16 | sources/procedures  |     |                |
    |   7    | constraints/primaries  |  17 | views               |     |                |
    |   8    | constraints/foreigns   |  18 | mviews              |     |                |
    |   9    | constraints/checks     |  19 | sources/triggers    |     |                |
    |  10    | constraints/uniques    |  20 | tests/packages      |     |                |


> If you use the flag -a/--apply then the release will be directly applied to the current environment.


#### Additional arguments in init mode:

- ***keepFolder***

With the flag ``-k / --keepfolder`` the working directory, which is created in the depot to create the actual artifact, is not deleted. Especially in the beginning, when you don't have so much experience with dbFlow, this option is helpful. So after creating the artifact you can navigate to the corresponding directory and have a look at the created scripts and copied files.

- ***oneFile***

With the flag ``-o / --onefile`` every file the install files refer to is written into them (with the APEX install files too), so the artifact holds only these install files instead of the `db`, `apex`, `rest` and `reports` folders. Use it when you hand the release to someone who runs it with SQL*Plus or SQLcl by hand: `apply.sh` cannot deploy such an artifact, and `--apply` is refused with it.



### patch

Example: `.dbFlow/build.sh --patch --version 1.1.0`

By using the flag ``-p/--patch`` a patch release is created. Additionally you need the target version of the release. With the flag ``-v/--version`` you name the version of the release.

In a **patch** release all changed files are determined. These files then become part of the deployment. Which files are considered as modified is determined by Git. With the parameters ``-s/--start`` (defaults to ORIG_HEAD) and ``-e/--end`` (defaults to HEAD) one can set these parameters explicitly. Which files become part of the **patch** can be output by using the ``-l/--listfiles`` flag.

> Start should always be at least one commit prior to the end commit.

The files from the directories ``\*/[ddl|dml]/init/\*`` are ignored. Additionally there is the import switch, which says, that if the table to be changed exists in the ``table`` folder **AND** in the ``table_ddl`` folder, **ONLY** the files with the same name from the ``table_ddl`` folder are imported.


!!! info "Order of the directories"

    | Num  | Folder                    | Num  | Folder                    | Num  | Folder                    |
    |------|---------------------------|------|---------------------------|------|---------------------------|
    |  01  |  .hooks/pre               |  12  |  constraints/primaries    |  23  |  mviews                   |
    |  02  |  ddl/patch/pre_${branch}  |  13  |  constraints/foreigns     |  24  |  sources/triggers         |
    |  03  |  dml/patch/pre_${branch}  |  14  |  constraints/checks       |  25  |  tests/packages           |
    |  04  |  ddl/patch/pre            |  15  |  constraints/uniques      |  26  |  ddl/patch/post_${branch} |
    |  05  |  dml/patch/pre            |  16  |  contexts                 |  27  |  dml/patch/post_${branch} |
    |  06  |  sequences                |  17  |  policies                 |  28  |  ddl/patch/post           |
    |  07  |  tables                   |  18  |  sources/types            |  29  |  dml/base                 |
    |  08  |  tables/tables_ddl        |  19  |  sources/packages         |  30  |  dml/patch/post           |
    |  09  |  indexes/primaries        |  20  |  sources/functions        |  31  |  jobs                     |
    |  00  |  indexes/uniques          |  21  |  sources/procedures       |  32  |  .hooks/post              |
    |  11  |  indexes/defaults         |  22  |  views                    |      |                           |


```shell
$ .dbFlow/build.sh --patch --version 1.1.0
$ .dbFlow/build.sh --patch --version 1.2.0 --start 1.0.0
$ .dbFlow/build.sh --patch --version 1.3.0 --start 71563f65 --end ba12010a
$ .dbFlow/build.sh --patch --version 1.4.0 --start ORIG_HEAD --end HEAD
```

For example, by using stage branches, you can merge the current state of the develop branch into the test branch and build the release by implicitly using the Git variables HEAD and ORIG_HEAD.

```shell
# make shure you have all changes
@develop$ git pull

# goto branch mapped to test-Stage
@develop$ git checkout test

# again: make shure you have all changes
@test$ git pull

# merge all chages from develop
@test$ git merge develop

# build the relase artifact
@test$ .dbFlow/build.sh --patch --version 1.2.0
```

#### Repair

If you want to put something only in a certain stage, for example because something went wrong in a release, so you want to clean it up, you can put these scripts in the directories `ddl/patch/pre_${branch}` or `dml/patch/pre_${branch}`. Since the concept is that branches are assigned to stages, these scripts will only be executed in those stages.


#### Additional arguments in patch mode:

- ***keepFolder***

With the flag ``-k / --keepfolder`` the working directory, which is created in the depot to create the actual artifact, is not deleted. Especially in the beginning, when you don't have so much experience with **dbFlow**, this option is helpful. So after creating the artifact you can navigate to the corresponding directory and have a look at the created scripts and copied files.

- ***transferAll***

In order to always transsper/copy all files, you can specify the ``-t / --transferall`` flag. In this case not only the changed files but all files will be included in the patch. During the deployment only the changed files will be applied within the DB directory.

- ***forceddl***

The -f / --forceddl flag can be used to force the execution of table_ddl files wheater the specific table file is new in the target branch or not.

- ***listFiles***

The -l / --listfiles flag can be used to check which files would be included in the artifact. With this option no actual build takes place.

- ***apply***

The -a / --apply flag can be used to apply the created artifact immediatly in to the current environment after building the patch.

- ***oneFile***

With the flag ``-o / --onefile`` every file the install files refer to is written into them (with the APEX install files too), so the artifact holds only these install files instead of the `db`, `apex`, `rest` and `reports` folders. Use it when you hand the release to someone who runs it with SQL*Plus or SQLcl by hand: `apply.sh` cannot deploy such an artifact, and `--apply` is refused with it.

### Option forceDDL

Since version 3, **dbFlow** uses Git to check whether a table script is new in a branch. If this is the case, the table script is executed from the tables folder and any existing table_ddl files for the table of the same name are ignored. This is good because you may have to customise a new table much more often until it is finally imported to Prod. On Prod the table is of course new and it is sufficient to import the create-table script. On Test, this table may already be several partial release cycles old. Only the alter-table scripts need to be imported here.
To switch off this behaviour, there is the --forceDDL option. This ensures that if the table_ddl files are present, they are always executed. (As before version 3).

### Excluding paths

Two arrays in `build.env` (see [Configuration](configuration.md#buildenv)) leave folders below the schema folders out of a release. Each entry is a folder path below `db/<schema>/`, such as `tests/packages`:

| Variable | Used by | Effect |
|----------|---------|--------|
| `EXCLUDE_SCAN_DB_PATHES` | `build.sh` | The folder is not scanned: its files do not become part of the artifact. An entry must name a folder of the order lists above exactly |
| `EXCLUDE_EXEC_DB_PATHES` | `apply.sh` | The files are in the artifact, but their lines in the install file are commented out, so they are not run. An entry matches the folder and everything below it |

```bash
# build.env: never ship the unit test packages
EXCLUDE_SCAN_DB_PATHES=( tests/packages )
```

Because `apply.sh` reads the `build.env` that comes with the artifact, both take effect for every instance the release goes to.



## apply

The apply.sh command applies a release to the respective configured database. The artifact is fetched from the depot and unpacked into the appropriate directory. Afterwards the installation scripts are executed. The environment variable STAGE, from the file apply.env, is used to determine the source directory of a release. The build script stores the artifacts in a directory in a depot that contains the current branch name. The naming of the variable STAGE is now used to get the artifact matching the stage / database connection.

![](images/depot_and_flow.png)

> With this method there can be n instances, which all point to the same depot directory.

!!! info

    I recommend to create a corresponding instance directory for each database and to version it as well. This directory should also contain a .dbFlow - submodule. It is sufficient to copy the files apply.env and build.env into the directory and to adjust the database connection and the stage.
    See: [Big picture](concept.md#big-picture)



### REST mode

With `CONN_MODE=REST`, `apply.sh` sends every file to rest_compile instead of running it with SQL*Plus or SQLcl, and checks the API level of the target before anything else. See [What a REST deployment does](rest-mode.md#what-a-rest-deployment-does).

### init

!!! danger "Warning"

    Importing an init release leads to data loss!



By specifying the ``-i/--init`` flag, an init release is retrieved from the depot and then applied. If no password is stored in the apply.env (this is recommended), it will be requested at the very beginning. Before an init release is applied, dbFlow asks you to confirm. In [CI mode](#ci-mode) this question is skipped.


```shell
$ .dbFlow/apply.sh --init --version 1.0.0
```

!!! info "CI/CD"

    Every variable of `apply.env` can also be provided from the outside, as an environment variable, and wins over the same variable in `apply.env`. See [Running in CI](#running-in-ci).

#### Schema clearing

Schema clearing drops every object in the project's schemas at the start of an init deployment, so that the release is built on empty schemas. It is **opt-in**: it happens only with `CLEAR_SCHEMA_ON_INIT=YES` (uppercase) in `apply.env` or the environment. With any other value, or none, the init deployment runs on the schemas as they are, and `apply.sh` says so in its log.

- A failed schema clearing stops the deployment, with a non-zero exit, before any file of the release is run.
- Tables tracked by a **flashback archive** are dropped too. That needs the FLASHBACK ARCHIVE ADMINISTER privilege; without it, clearing stops with ORA-20000 naming the privilege. It is a powerful privilege and not granted by default: uncomment `grant flashback archive administer` in the user scripts `setup.sh` writes to `db/_setup/users/`, only for schemas with flashback-archived tables, or let a DBA run `ALTER TABLE ... NO FLASHBACK ARCHIVE` before the init.
- **AQ queue tables** cannot be dropped by schema clearing (ORA-24005): drop them by hand before an init.
- The objects named `REST_COMPILE`, `REST_COMPILE_CONFIG` and `REST_COMPILE_LOGS` (rest_compile, see [REST mode](rest-mode.md)) are kept, in every connection mode: a project object of the same name is not dropped either.

In [CI mode](#ci-mode) `apply.sh --init` does not ask to confirm, so `CLEAR_SCHEMA_ON_INIT=YES` is the only safeguard: set it only in the `apply.env` of instances that may lose their data.

#### Additional arguments in init mode:

- ***noExtract***

When using ``-n/--noextract`` flag, dbFlow will not not move and extract then artifact from depot. This option can be used to extract files manually or use a already extracted artifact.


### patch

By specifying the ``-p/--patch`` flag, a patch release is imported from the depot and then applied. If no password is stored in the apply.env (this is recommended), it will be requested at the very beginning.

```shell
$ .dbFlow/apply.sh --patch --version 1.1.0
```

After the installation of a release, all resulting log and installation files are stored in the configured `LOG_PATH` under a version directory and *success* or *failure*. Failure of course only if the installation was aborted due to an error.

#### Additional arguments in patch mode:

- ***noExtract***

When using ``-n/--noextract`` flag, dbFlow will not not move and extract then artifact from depot. This option can be used to extract files manually or use a already extracted artifact.

- ***redoLog***

Now it can happen that you want to continue the installation after an interruption at the same place. For this the parameter ``-r/--redolog`` is used. If you specify the log file of the previous installation, it will be analyzed and continued with the step that leads to an abort.

```shell
$ # get and copy the failed patch to instance folder
$ cp ../depot/test/failure/patch_1.1.0.tar.gz ./
$
$ # apply patch by installing only the uncalled db scripts
$ .dbFlow/apply.sh --patch --version 1.1.0 --redolog ./_log_path/test/failure/20230613121314_dpl_patch_1.1.0.log
```


### Interactive Execution

By using the option `-s/--stepwise` you are able to run the execution stepwise. Before each section of execution you will be asked to proceed.
In [CI mode](#ci-mode) no one can answer, so `apply.sh -s` stops with an error before anything is deployed.


!!! note "Note"

    Keep in mind that you have to implement the fixes by your own. dbFlow won't reverse anything. When you want to clean you accidental applied files, you have to ship a cleanup script and put it in your stage folders: `ddl/patch/pre_${branch}` or `dml/patch/pre_${branch}`

## release

Most of the time we do a patch release. So in these cases you have to:

1. Change to the target branch
2. Merge the source branch into it
3. Build the patch
4. If necessary tag the version in Git *(optional to be implemented)*
5. Apply the version in the target environment *(optional)*

You don't have to do these steps manually if you use the ``.dbFlow/release.sh`` script. Here you can simply specify your target branch and the script does the appropriate steps to merge the respective branches itself.
By omitting the parameters you can also see what is needed.

```shell
Usage:
  ./release.sh --source <branch> --target <branch> --version <label> [--build]

Options:
  -h | --help             - Show this screen
  -d | --debug            - Show additionaly output messages
  -s | --source <branch>  - Optional Source branch (default current)to merge target branch into and determine the files to include in patch
  -t | --target <branch>  - Required Target branch to reflect the predecessor of the source branch
  -g | --gate             - Optional Gate branch to free source branch. If this is set, then the source branch will be merged into that
  -v | --version <label>  - Required label of version this artifact represents (optional when buildflag is submitted)
                          - Set <label> to major, minor or patch and the next semantic version is calculated automatically

  -b | --build            - Optional buildflag to create 3 artifact for using as nighlybuilds
  -a | --apply <folder>   - Optional path to apply the build(s) when buildflag is set
  -k | --keep             - Optional flag to keep folders in depot path (will be passed to build.sh)
  -f | --forceddl         - Optional flag to switch off checking for new table-file through git itself.
                            This will run table_ddl scripts when matching table is present in patch mode

Examples:
  ./release.sh --target release --version 1.2.3
  ./release.sh --source release --target test --version 1.2.3
  ./release.sh --source develop --target master -b
  ./release.sh --source develop --gate release --target test --version 2.0.3 --apply ../instances/test
```

!!! success "Recommendation"

    **release.sh** does the handling / merging of the branches for you and calls build.sh afterwards. If you have the specific instance directory at hand "../instances/test" you can apply the patch directly by ommiting the corresponding args.


```shell
  .dbFlow/release.sh --source test --target master --version 1.2.3
```

### Source branch

Use the option `-s/--source <branch>` to specifiy which branch will be merged into the target branch. This option is optional and when not present the current branch will be taken.

### Target branch

Use the option `-t/--target <branch>` to specifiy to which branch the changes will be merged into. This option is **required**.

### Version identifier

This option is required, when not running as nightly build tests (`-b/--build` ). You have to use semantinc naming conventions, which can be found here: [https://semver.org/](https://semver.org/).
Since version 3 are allowed to place as argument on of the following constants: major|minor|patch . In this case dbFlow will calculate the next version number based on the last version tag. When this is not possible maybe due to a not present semver tag, dbFlow will cancel with an error.

If the version tag already exists on another commit, dbFlow asks whether to recreate the tag on the target branch. In [CI mode](#ci-mode) the tag is moved without asking.

```shell
  .dbFlow/release.sh --source test --target master --version minor
```

#### Additional arguments for release:

- ***gate***

You can use a gate branch when releasing to a specific target branch. This will merge the changes throuth a gate branch in order to have the ability to work on future features.

```shell
$ .dbFlow/release.sh --source develop --gate release --target test --version 1.2.3
```
When looking at the git flow picture it becomes clear.

![](images/gitflow_01.png)


- ***build***

The release script can build three artifacts for you (flag ``-b/--build``). This functionality is for the so-called nightly builds. Here an initial release of the predecessor, a patch of the successor, and an initial release of the successor are built. Using a CI/CD server, such as Jenkins, you can then create these 3 artifacts and install them one after the other on the corresponding instance and of course test them. This creates 3 artifacts. These represent the current initial release, the previous initial release and the current patch release. All 3 artifacts can then be imported into the target environment in the appropriate order.


```shell
.dbFlow/release.sh --source develop --target master --build
```

- ***apply***

With the option ``-a/--apply`` and the following argument of the instance directory, the release or releases (nightly builds) will be applied directly to the target instance.

```shell
$ .dbFlow/release.sh --source develop --target master --build --apply ../instances/nightly
```

- ***keep***

The ``-k/--keep`` option prevents the working folders in the depot directory from being deleted.

## Running in CI

In a CI/CD pipeline nobody answers questions and secrets come from the pipeline, not from files. dbFlow handles this with CI mode and environment overrides.

### CI mode

A run is in **CI mode** when no one is at the keyboard: the environment variable `DBFLOW_JENKINS` is set (any value), or stdin is not a terminal (a CI/CD job, a coding agent, `< /dev/null`, a pipe). In CI mode no dbFlow script waits for input. Each question either takes its default or stops the run with an error message and a non-zero exit code:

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

One check is not CI mode: when the depot is a git repository with a remote, `build.sh` commits and pushes the artifact to it. Only `DBFLOW_JENKINS` skips that push, with an info line saying so. Runs without a terminal but without `DBFLOW_JENKINS` (an IDE extension, a coding agent) still push.

So in CI/CD, provide every value dbFlow would otherwise ask for (passwords, `DB_ADMIN_USER`, ...) as environment variables or in `apply.env`.

#### Environment overrides apply.env

Every variable that exists in the environment when a dbFlow script starts wins over the variable of the same name in `apply.env`, **even when it is empty** ([ADR 0002](adr/0002-environment-overrides-apply-env.md)). A pipeline that exports `DB_APP_PWD` keeps its password, even if `apply.env` contains a blank `DB_APP_PWD=` line, and `export STAGE=` empties a `STAGE` set in `apply.env`.

- The rule covers `apply.env` only. `build.env` is versioned project configuration and is not affected; a variable set in `build.env` does not count as an environment value.
- `build.env` and `apply.env` only assign values to variables ([ADR 0008](adr/0008-env-files-hold-only-assignments.md), see [Env files hold only assignments](setup.md#env-files-hold-only-assignments)). Every dbFlow script checks them before loading them and stops with an error naming the file, the line number and the line when one holds a command, a block or a value spanning several lines. A value that has to differ per stage or needs a command to compute is set in that instance's `apply.env` or exported by the pipeline.
- A line inside `apply.env` that uses a variable, such as `URL=${DB_TNS}/ords`, uses the value `apply.env` itself sets for `DB_TNS` (earlier in the file), not the environment override: the overrides are put back after the whole file is read.
- Each run prints one line with the **names** (never the values) of the variables taken from the environment, e.g. `DB_TNS, DB_APP_PWD <- environment`. The line lists only variables that `apply.env` also defines, so there is no line when there is no `apply.env` or no variable is in both. Watch out for a variable still exported in your shell from another project (`DB_TNS`, for example): it silently changes the target, the line tells you.
- Passwords that came from the environment are never written to `apply.env`. Only passwords from `apply.env` itself are written back, base64 encoded behind a leading `!` (a stored password, not encryption). A value that refers to a variable, such as `DB_APP_PWD=${CI_SECRET}`, stays as it is.
- The environment is the one the first dbFlow script started with. The feature scripts `setup.sh --install` runs reuse it, so variables `setup.sh` exports itself do not count as environment values, and the line is printed once. Only a script started directly by a script that sourced `lib.sh` reuses that script's environment. Any other script records its own, also one started from an interactive shell in which you once sourced `lib.sh`. `scripts/setup/rest_compile/test_endpoints.sh` follows the same rule when it loads `apply.env`.

### Passwords in a pipeline

Give the passwords as environment variables from the pipeline's secret store: `DB_APP_PWD` (and `DB_ADMIN_PWD` for `setup.sh --install`), or in REST mode `REST_CLIENT_TOKEN` and `REST_OAUTH_BASIC_B64`. In MULTI and FLEX, a `DBFLOW_<schema>_PWD` variable makes dbFlow connect directly as that schema instead of by proxy; the schema is the folder name without a number prefix, so `db/1_hr` uses `DBFLOW_hr_PWD`. When every schema being deployed has one, `DB_APP_PWD` is not needed. In SINGLE, dbFlow always connects as `DB_APP_USER`, and `DBFLOW_<schema>_PWD` is ignored.

### Generating the env files in a pipeline

To write `build.env` and `apply.env` without questions, export the `wiz_*` variables and run `setup.sh` with `--wizard` (`-w`), which does **not** start the wizard (see [Without wizard](setup.md#without-wizard)):

```bash
export wiz_project_mode=S wiz_conn_mode=SQLNET wiz_build_branch=build wiz_create_changelogs=N \
       wiz_depot_path=_depot wiz_stage=test wiz_sqlcli=sqlplus wiz_logpath=_log \
       wiz_clear_schema_on_init=NO wiz_db_tns=db:1521/freepdb1 wiz_db_admin_user=sys wiz_db_app_user=demo
.dbFlow/setup.sh -g demo -w --envonly
```

Answers piped into the interactive wizard are not supported.

!!! note "Not covered"

    `setup.sh --add_workspace` and the project wizard (`setup.sh --generate` without `-w`) are meant for development and still expect someone at the keyboard.

## APEX import targets

`apply.sh` imports every APEX application of the release into a workspace, with a parsing schema and an application id. These come from the project and can be changed per instance in `apply.env` (see [Configuration](configuration.md#applyenv)):

| | SQLNET, SINGLE | SQLNET, MULTI and FLEX | REST |
|---|---|---|---|
| Workspace | `APEX_WORKSPACE`, else `WORKSPACE` from `build.env` | `APEX_WORKSPACE`, else `WORKSPACE` (MULTI) or the workspace folder of the application (FLEX) | the workspace of the schema rest_compile is installed in (`REST_WORKSPACE`) |
| Parsing schema | `DB_APP_USER` | the schema of the application's folder, without a number prefix | `REST_APP_SCHEMA` |
| Application id | `APP_ID_MAP`, else the exported id plus `APP_OFFSET` | `APP_ID_MAP`, else the exported id plus `APP_OFFSET` | `APP_ID_MAP`, else the exported id |

- `APP_ID_MAP` maps each exported id to its id on this instance, `source:target[,source:target]`, such as `APP_ID_MAP="1111:12120"`. When it is set, `APP_OFFSET` is ignored, and an application missing from the map stops the deployment.
- `APP_OFFSET` is added to every exported id, for instances that host several copies of an application. The exported application alias is kept when it is free on the instance.
- The folder under `db/` keeps its name; only the targets change. For example, a project with the folder `db/ati` deployed into a workspace of its own on a shared instance:

```bash
APEX_WORKSPACE=APEX_DX
DB_APP_USER=WKSP_APEXDX
APP_ID_MAP="1111:12120"
```

Before it changes anything (before the redo log, file deletions, setting the applications unavailable, or the hooks), `apply.sh` checks over SQLNET that each workspace exists and that its parsing schema is assigned to it, and resolves each application id. The application itself need not exist yet. A wrong assignment stops the deployment with exit 2: the log and the extracted artifact are kept, `version.md` is not written. Correct `apply.env` and run the same release again, with `--noextract` to reuse the extracted artifact. The import checks the assignment once more, so an import never falls back to the application's exported id.

Only the applications of the release are checked. In REST mode rest_compile always imports into its own workspace and schema (see [What a REST deployment does](rest-mode.md#what-a-rest-deployment-does)).
