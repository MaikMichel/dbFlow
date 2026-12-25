# Setup { #getting-startet }

This page covers `setup.sh`: getting dbFlow, creating a project, installing it into a database and preparing further instances. Without arguments, every dbFlow script shows its help.

## Requirements

To use **dbFlow**, all you need is:

* [Git]
* [SQLPlus inkl. Oracle Client] or [SQLcl]
* bash
    - on Windows included as git-bash
    - on MacOS included as bash (old) or zsh (unstable)
    - on Linux it just should work

   [Git]: https://git-scm.com/downloads
   [SQLPlus inkl. Oracle Client]: https://www.oracle.com/database/technologies/instant-client/downloads.html
   [SQLcl]: https://www.oracle.com/de/tools/downloads/sqlcl-downloads.html

The scripts also rely on these tools of the platform:

| Where | What is needed | Why |
| ----- | -------------- | --- |
| Linux | GNU coreutils and GNU grep. BusyBox (e.g. Alpine) is not supported | `build.sh` copies with `cp --parents`, `apply.sh` uses `grep -P` |
| macOS | `rsync` | `build.sh` copies with `rsync -R` instead of `cp --parents` |
| `apply.sh --redolog` | bash 4 or later (the bash that comes with macOS is 3.2) | the redo log is read into an associative array (`declare -A`) |
| [REST mode](rest-mode.md) (`CONN_MODE=REST`) | `curl`, `jq`, `zip` | requests go out with `curl` as zipped payloads; `jq` reads the responses (OAuth mode does not work without it) |
| rest_compile's `test_endpoints.sh` | `curl`, `jq`, `unzip` | it checks a REST installation and unpacks the exports it gets |
| `setup.sh --install` with features | internet access to GitHub, `curl`, `unzip` | the feature scripts download the latest release of each tool from GitHub |
| CI/CD | no terminal or `DBFLOW_JENKINS` set | see [CI mode](deployment.md#ci-mode): no script waits for input, and variables in the environment win over `apply.env` ([Environment overrides apply.env](deployment.md#environment-overrides-applyenv)) |

## Installation { #installation }

dbFlow is a Git submodule in your project. The folder **must** be named `.dbFlow`. With a submodule you decide yourself when to update, and you can always go back to an older version.

### In a new project { #starting-a-new-project }

```bash
mkdir demo && cd demo
git init
git submodule add https://github.com/MaikMichel/dbFlow.git .dbFlow
```

### In an existing project { #initialize-an-existing-project }

```bash
cd demo
git submodule add https://github.com/MaikMichel/dbFlow.git .dbFlow
```

### With one line { #or-with-a-one-liner }

The install script runs `git init` if necessary and adds the submodule:

```bash
# in the current folder
curl -sS https://raw.githubusercontent.com/MaikMichel/dbFlow/master/install.sh | bash

# or in another folder
curl -sS https://raw.githubusercontent.com/MaikMichel/dbFlow/master/install.sh | bash -s <targetfolder>
```

### Cloning a project that already uses dbFlow { #clone-an-existing-dbflow-project-multiple-steps }

<span id="clone-an-existing-dbflow-project-one-step"></span>

```bash
git clone --recursive https://your-git-server/your_project.git
cd your_project
.dbFlow/setup.sh --apply
```

The last command writes your own `apply.env`, because that file is not part of the repository. If you cloned without `--recursive`, get dbFlow with `git submodule update --init --recursive`.

If the scripts cannot be executed, run `chmod +x .dbFlow/*.sh`.

## Setting up a project { #setting-up-a-project }

A project has two settings files:

| File | Describes | In Git? |
|---|---|---|
| `build.env` | the project: its name, mode, workspace | yes |
| `apply.env` | one instance: its connection, stage, passwords | no, it is in `.gitignore` |

[Configuration](configuration.md) lists every variable of both.

Every variable in `apply.env` can also come from the environment, for example from a CI pipeline, and then [wins over the file](deployment.md#environment-overrides-applyenv). `setup.sh` writes `apply.env` so that only you can read it (mode 600). The passwords in it are base64 encoded, which is **not** encryption.

### Generate a project { #generate-project }

```bash
.dbFlow/setup.sh --generate <project_name>
```

The wizard asks these questions. Enter accepts the default in brackets:

| Question | Notes |
|----------|-------|
| Which connection mode should be used? **==SQLNET==** or **==REST==** [SQLNET] | How dbFlow reaches the database. With `REST` the project mode is always `SINGLE`, and the questions about the database connection are replaced by the ones about [REST mode](rest-mode.md#configuring-applyenv) |
| Which dbFlow project mode do you want to use? **==S==**ingle, **==M==**ulti or **==F==**lex [M] | See [project-modes] |
| When running release tests, what is your prefered branch name [build] | The branch `release.sh --build` builds release tests (nightly builds) on |
| Would you like to process changelogs during deployment [N] | Builds changelogs from the commit messages (see [changelog]) |
| What is the schema the changelog is processed with [schema_name] | Only in `MULTI` and `FLEX`, and only with changelogs: the schema that runs the changelog template (see [changelog]) |
| Enter database connections [localhost:1521/freepdb1] | The connection string `host:port/service` |
| Enter username of admin user (admin, sys, ...) [sys] | This user runs the scripts in `db/_setup` |
| Enter password for sys [leave blank and you will be asked for] | Written to `apply.env`, base64 encoded, which is not encryption. When `apply.env` already has a password for this user, a blank answer keeps it |
| Enter password for deployment_user (proxyuser: ?_depl) [leave blank and you will be asked for] | The same for the deployment user. In `SINGLE` the question names the schema user instead |
| Enter app id mapping source:target [,source:target] | Target ids of the APEX applications on this instance. Leave it blank to keep the exported ids (see [APEX import targets](deployment.md#apex-import-targets)) |
| Enter path to depot [_depot] | The path to the depot, relative to the project or absolute. A depot inside the project is added to `.gitignore` (see [depot]) |
| Enter stage of this configuration mapped to branch (develop, test, master) [develop] | The branch whose releases this instance gets |
| Install with sql(cl) or sqlplus? [sqlplus] | The SQL client that runs the scripts |
| Enter path to place logfiles and artifacts into after installation? [_logs] | Logs and installed files of every deployment are kept here, also of a failed one |
| Clear target schema on init deployment? [NO] | `YES` drops every object in the schemas at the start of an init deployment (see [Schema clearing](deployment.md#schema-clearing)) |
| Do you wish to generate and install default tooling? (Logger, utPLSQL, teplsql, tapi) [Y] | Copies the install scripts of these tools to `db/_setup/features`. Delete the ones you do not need before you run the installation, or add your own |
| Enter application IDs (comma separated) you wish to use initialy (100,101,...) | Creates the folders for these APEX applications. Not asked in `FLEX` |
| Enter restful Moduls (comma separated) you wish to use initialy (api,test,...) | Creates the folders for these REST modules. Not asked in `FLEX` |

  [changelog]: features.md#generating-changelogs
  [project-modes]: concept.md#project-types
  [depot]: concept.md#depot

The project folders and the scripts in `db/_setup` are then created. Change them as you like, or add your own files.

### Install a project { #install-project }

```bash
.dbFlow/setup.sh --install
```

This runs the scripts in `db/_setup` as the admin user. They create the schemas, the workspace and everything else your project depends on. The folders run in this order, and the files in each one alphabetically:

1. `tablespaces`
2. `directories`
3. `users`
4. `features`
5. `workspaces`
6. `acls`

dbFlow asks for `DB_ADMIN_USER`, `DB_ADMIN_PWD` and `DB_APP_PWD` if they are not set. In [CI mode](deployment.md#ci-mode) it stops instead and names the missing variable.

!!! danger "`--force` deletes data"

    If one of the schemas or the workspace already exists, the installation stops and changes nothing. With `.dbFlow/setup.sh --install --force` it **drops** the schemas, the workspace and the features and creates them again.

After the first installation, commit everything and create a branch for each stage, such as `test` and `master`, so that all of them start from the same state.

### Without the wizard { #without-wizard }

With `--wizard` (`-w`), `setup.sh` asks nothing and reads the answers from `wiz_*` environment variables. The name is misleading: the flag turns the wizard **off**. Use it in scripts and pipelines.

A complete example for a `SINGLE` project with SQL*Net:

```bash
export wiz_project_mode=S wiz_build_branch=build wiz_create_changelogs=N \
       wiz_depot_path=_depot wiz_stage=develop wiz_sqlcli=sqlplus wiz_logpath=_log \
       wiz_clear_schema_on_init=NO \
       wiz_db_tns=localhost:1521/freepdb1 wiz_db_admin_user=sys wiz_db_app_user=demo
.dbFlow/setup.sh --generate demo --wizard
```

With `--envonly` (`-e`) in addition, only `build.env` and `apply.env` are written.

**Rules**

- The project name is the one given with `--generate`. A `wiz_project_name` in the environment is ignored, and so is `env_only`.
- Everything is checked before the first file is written. If a required variable is missing or a mode is unknown, `setup.sh` names it, writes nothing and exits with `1`.
- A required variable may be empty, except `wiz_project_mode`.

**All variables**

| Variable | Meaning | Default | Used by |
|----------|---------|---------|---------|
| `wiz_project_mode` | Project mode: `S`, `M`, `F` or `SINGLE`, `MULTI`, `FLEX` (any case) (see: [project-modes]). Must not be empty | **required** | all |
| `wiz_conn_mode` | Connection mode `SQLNET` or `REST`, `CONN_MODE` in `apply.env`. `REST` only works with `SINGLE` | `SQLNET` | all |
| `wiz_build_branch` | Branch for release tests, `BUILD_BRANCH` in `build.env` | **required** | all |
| `wiz_create_changelogs` | `Y` writes the changelog settings to `build.env` and copies the template to `reports/changelog` (see: [changelog]) | **required** | all |
| `wiz_chl_schema` | Schema the changelog is processed with, `CHANGELOG_SCHEMA` | SINGLE: `<project_name>`, MULTI/FLEX: `<project_name>_app` | `wiz_create_changelogs=Y` |
| `wiz_depot_path` | Path to the depot, `DEPOT_PATH` (see: [depot]) | **required** | all |
| `wiz_stage` | Stage this configuration is mapped to, `STAGE` | **required** | all |
| `wiz_sqlcli` | CLI that runs the SQL scripts, `sqlplus` or `sql` (SQLcl; `sqlcl` is written as `sql`), `SQLCLI` | **required** | all |
| `wiz_logpath` | Path for logs and artifacts after installation, `LOG_PATH` | **required** | all |
| `wiz_clear_schema_on_init` | `YES` or `NO`, `CLEAR_SCHEMA_ON_INIT`: `YES` clears the schemas at the start of an init deployment (see [Schema clearing](deployment.md#schema-clearing)). Empty takes the default | `CLEAR_SCHEMA_ON_INIT` from `apply.env` or the environment, else `NO` | all |
| `wiz_app_id_map` | APEX app id mapping `source:target[,source:target]`, `APP_ID_MAP` | `APP_ID_MAP` from `apply.env` or the environment, else a commented example | all |
| `wiz_app_offset` | Number added to each APEX app id on import, `APP_OFFSET`. Only used with `SQLNET` and without `APP_ID_MAP` | `APP_OFFSET` from `apply.env` or the environment, else `0` | all |
| `wiz_with_tools` | `Y` copies the default features (Logger, utPLSQL, teplsql, tapi) to `db/_setup/features` | none: no features | all, not with `--envonly` |
| `wiz_apex_ids` | Comma separated APEX application ids, creates `apex/f<id>` and `static/f<id>` | none | SINGLE, MULTI, not with `--envonly` |
| `wiz_rest_modules` | Comma separated REST modules, creates `rest/modules/<module>` | none | SINGLE, MULTI, not with `--envonly` |
| `wiz_db_tns` | Connection `host:port/service`, `DB_TNS` | **required** | SQLNET |
| `wiz_db_admin_user` | Admin user for the scripts in `db/_setup` (`sys`, `admin`, ...), `DB_ADMIN_USER` | **required** | SQLNET |
| `wiz_db_admin_pwd` | Password of the admin user, written as a stored password, `DB_ADMIN_PWD`. Unset or empty keeps the stored password of an unchanged `DB_ADMIN_USER` | the stored password, else none: asked for when needed | SQLNET |
| `wiz_db_app_user` | Deployment user, `DB_APP_USER`. SINGLE: the schema user itself, MULTI/FLEX: the proxy user (the wizard uses `<project_name>_depl`) | **required** | SQLNET |
| `wiz_db_app_pwd` | Password of the deployment user, written as a stored password, `DB_APP_PWD`. Unset or empty keeps the stored password of an unchanged `DB_APP_USER` | the stored password, else none: asked for when needed | SQLNET |
| `wiz_rest_sql_url` | `REST_SQL_URL`, e.g. `https://host/ords/<alias>/dbflow/deploy`, where `<alias>` is the ORDS alias printed by the REST install script (the wizard asks for the ORDS base URL and the alias and builds both URLs) | **required** | REST |
| `wiz_rest_app_schema` | Target app schema, `REST_APP_SCHEMA` | **required** | REST |
| `wiz_rest_workspace` | Target workspace, `REST_WORKSPACE` | **required** | REST |
| `wiz_rest_oauth_token_url` | `REST_OAUTH_TOKEN_URL`, e.g. `https://host/ords/<alias>/oauth/token`, same `<alias>` as in `REST_SQL_URL` | **required** | REST |
| `wiz_rest_oauth_basic_b64` | Base64 of `client_id:client_secret`, `REST_OAUTH_BASIC_B64` | **required** | REST |
| `wiz_rest_uses_oauth` | `TRUE` or `FALSE`, `REST_USES_OAUTH` | `TRUE` | REST |
| `wiz_rest_client_token` | Client token, `REST_CLIENT_TOKEN`, printed once by the rest_compile install script (`install.sql` or `install_no_oauth.sql`) on the first install; `exec rest_compile.rotate_client_token` creates a new one (see [Rotating the client token](rest-mode.md#rotating-the-client-token)). A token from the environment is never written | the token from `apply.env`, else a comment line | REST |

### Only the settings files { #just-environment }

```bash
.dbFlow/setup.sh --generate <project_name> --envonly
```

This writes `build.env` and `apply.env` without any project folders. Use it for an instance directory, which gets its files from the depot.

### Copy the setup to another instance { #copy-project }

```bash
.dbFlow/setup.sh --copyto <target-path>
```

This prepares an instance directory: it copies `db/_setup`, `build.env` and `apply.env` there and adds dbFlow as a submodule. The copied `apply.env` still points to **your** database. Change at least `DB_TNS`, `STAGE`, `DEPOT_PATH` and the passwords before you run `.dbFlow/setup.sh --install` there.

### Only apply.env { #generating-applyenv-only }

```bash
.dbFlow/setup.sh --apply
```

Use this after cloning a project: it asks only for the settings of your instance.

#### Running it again { #running-it-again }

You can run `--apply` again at any time. The current values are then the defaults.

| Kept | Details |
|---|---|
| Values the wizard does not ask for | `APP_OFFSET`, `TEAMS_WEBHOOK_URL`, `VAR_LIST`, in REST mode also `REST_PROXY` and `REST_CLIENT_TOKEN`. Without the wizard also `CLEAR_SCHEMA_ON_INIT`, if `wiz_clear_schema_on_init` is not set |
| Your own variables | Copied exactly as they are, to the end of the file. Your own comment lines are not kept |
| Stored passwords | Kept as long as their user stays the same. A blank answer, or an empty `wiz_db_app_pwd` or `wiz_db_admin_pwd`, keeps the password. A new one replaces it |

| Not kept | Details |
|---|---|
| Values of the other connection mode | Switching from `REST` to `SQLNET` drops the `REST_*` lines with the client token. Switching to `REST` drops both passwords |
| Variables that nothing reads any more | `REST_APP_ID_MAP`, `DO_NOT_CLEAR_SCHEMA_ON_INIT`, `DB_PASSWORD`, `DB_ADMINUSER`, `USE_PROXY`, `APEX_USER` |

**Values from the environment** win over the ones in the file and are written to the new file, except secrets:

- A password from the environment is never written. Give it as `wiz_db_app_pwd` if you want it in the file.
- `REST_CLIENT_TOKEN` is written only from `wiz_rest_client_token` or the previous file.
- Your own variables keep the value from the file.

To remove a stored password, set `DB_APP_PWD=` in `apply.env` by hand. A reference such as `DB_APP_PWD=${CI_SECRET}` stays a reference. If `apply.env` holds a line that is not allowed (see the next section), `--apply` stops before it writes anything.

### What is allowed in the settings files { #env-files-hold-only-assignments }

`build.env` and `apply.env` only assign values. They do not run commands. dbFlow checks both files before it loads them and stops with the file and the line number if it finds anything else ([ADR 0008](adr/0008-env-files-hold-only-assignments.md)). For `build.env` it also shows the line. For `apply.env` it shows only the name of the variable, because the line can hold a password.

**Allowed:**

- blank lines and comments
- `NAME=value` or `export NAME=value`, also with a comment behind it
- a list on one line: `NAME=( one two "three four" )`
- other variables in a value: `APP_SCHEMA=${PROJECT}_app`

Quote a value with spaces or special characters, and quote it **as a whole**.

**Not allowed**, with what to write instead:

```bash
# rejected                                      # write instead
DEPOT_PATH=$(pwd)/../depot                      DEPOT_PATH=../depot
APP_SCHEMA="${PROJECT}"_app                     APP_SCHEMA="${PROJECT}_app"
PORTS=( [I]=8080 )                              PORTS=( [0]=8080 )
TIMEOUT=$[60*5]                                 TIMEOUT=300
if [[ $STAGE == prod ]]; then HOOK=prod; fi     HOOK=prod   # in the apply.env of the prod instance
```

If a value differs per instance, set it in the `apply.env` of that instance or in the environment of your pipeline.

??? info "All rules in detail"

    A value or list element is, on one line, one of these: unquoted without spaces, `'single quoted'` or `"double quoted"`. A `#` inside quotes is part of the value.

    Rejected are:

    - values that are only partly quoted: `A="${PROJECT}"_app`, `A="a"'b'`, `A=$'…'`
    - commands: `$(…)`, backticks, `;`, `&&`, `||`, `|`, redirects, and `if`, `case` or function blocks
    - values that span several lines
    - the old arithmetic `$[…]`, as in `B=$[1+2]` or `B="$[Y]"`. Write the result, `B=3`. For the text itself write `\$[Y]` or `'$[Y]'`
    - parameter transformations such as `${NAME@P}` and indirect references such as `${!NAME}`. The keys of a list, `${!X[@]}` and `${!X[*]}`, are allowed
    - an index, offset or length that is not a plain number: `${X[Y]}`, `${X:Y}`, `${X:0:Y}`. Write `${X[0]}`, `${X:1}` or `${X:0:3}`, and a negative offset in double quotes, `"${X: -1}"`
    - list elements with an index that is not a plain number: `A=( [Y]=v )`, `A=( [$Y]=v )`, `A=( [i+1]=v )`, `A=( ["k"]=v )`, `A=( []=v )`, `A=( [-1]=v )`. Write `A=( [0]=v [12]="x" [13]+=y )` or leave the index out

    dbFlux reads the same files as plain `NAME=value` lines. It does not resolve variables such as `${PROJECT}` or lists.

### Debug files { #debug-files }

With `DBFLOW_DEBUG`, `apply.sh` in REST mode writes files to `<LOG_PATH>/debug_<version>` that may contain secrets. The generated `.gitignore` excludes them.

### REST targets { #rest-targets }

In REST mode there is no `setup.sh --install`. You install rest_compile in the target schema by hand instead, see [REST mode](rest-mode.md).
