# Getting startet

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
| REST mode (`CONN_MODE=REST`) | `curl`, `jq`, `zip` | requests go out with `curl` as zipped payloads; `jq` reads the responses (OAuth mode does not work without it) |
| `setup.sh --install` with features | internet access to GitHub, `curl`, `unzip` | the feature scripts download the latest release of each tool from GitHub |
| CI/CD | no terminal or `DBFLOW_JENKINS` set | see [CI mode](deployment.md#ci-mode): no script waits for input, and variables in the environment win over `apply.env` ([Environment overrides apply.env](deployment.md#environment-overrides-applyenv)) |


## Installation

Basically, installing **dbFlow** consists of nothing more than initializing a directory with git and then cloning the repository as a submodule from GitHub. If you are using an existing git directory / project, cloning the submodule is all you need to do.

> The cloning of **dbFlow** as a submodule has the advantage that you can source new features and bugfixes directly from Github. In addition, you always have the possibility to fall back on an older **dbFlow** version through branching.

!!! warning "Important!"

    dbFlow **MUST** exist as a folder named ".dbFlow"

### Starting a new Project

```bash
# create a folder for your project and change directory into
$ mkdir demo && cd demo

# init your project with git
$ git init

# clone dbFlow as submodule
$ git submodule add https://github.com/MaikMichel/dbFlow.git .dbFlow

```


### Initialize an existing Project

```bash
# change into your project directory
$ cd demo

# clone dbFlow as submodule
$ git submodule add https://github.com/MaikMichel/dbFlow.git .dbFlow

```

### Or with a One-Liner

```bash

# Without parameter current directory is used
curl -sS https://raw.githubusercontent.com/MaikMichel/dbFlow/master/install.sh | bash

# Add targetfolder as parameter
curl -sS https://raw.githubusercontent.com/MaikMichel/dbFlow/master/install.sh | bash -s <targetfolder>

```

### Clone an existing dbFlow project (multiple steps)
```bash

# create project folder and change into
mkdir your_project && cd your_project

# clone the repo itself
git clone https://path-to-your-db-flow-project-where-dbFlow-is-already-installed.git .

# pull submodule(s) => .dbFlow
git submodule update --init --recursive

```

### Clone an existing dbFlow project (one step)
```bash

# clone the repo recursive and change into it
git clone --recursive https://path-to-your-db-flow-project-where-dbFlow-is-already-installed.git your_project && cd your_project

```

> Sometimes it can happen that the bash files cannot be executed. If this is the case, explicit permissions must be granted here. (`chmod +x .dbFlow/*.sh`)


## Setting up a project

To configure a **dbFlow** project, set it up initially with the command `.dbFlow/setup.sh --generate <project_name>`. After that some informations about the project are expected. All entries are stored in the two files `build.env` and `apply.env`. `build.env` contains information about the project itself and `apply.env` contains information about the database connection and environment. The filename `apply.env` is stored in the file `.gitignore` and should not be versioned. Since this file contains environment related information, it is also exactly the one that changes per instance / environment. `setup.sh` writes `apply.env` with mode 600 (only you can read it), also when it rewrites an existing one, and `apply.sh` keeps that mode when it writes a password back encoded. The generated `.gitignore` also lists `<LOG_PATH>/debug_*` (`_logs/debug_*` by default): the debug artefacts `apply.sh` writes with `DBFLOW_DEBUG` may hold secrets. All settings in this file can be entered also from "outside", in order to fill these for example from a CI/CD Tool. A variable in the environment always wins over the same variable in `apply.env`, even when it is empty (see [Environment overrides apply.env](deployment.md#environment-overrides-applyenv)).

### Env files hold only assignments

`build.env` and `apply.env` are env files: they only assign values to variables ([ADR 0008](adr/0008-env-files-hold-only-assignments.md)). dbFlow checks both before it loads them and stops with an error naming the file, the line number and the line when one holds anything else. Allowed lines are:

- blank lines and comments, also indented
- `NAME=value` or `export NAME=value`, also indented, optionally followed by ` # comment`
- a bash array on one line: `NAME=( word word "quoted word" )`

A value (or array element) is, on one line, unquoted without spaces, `'single quoted'` or `"double quoted"`, quoted as a whole: `A="${PROJECT}"_app`, `A="a"'b'` and `A=$'…'` are rejected, write `A="${PROJECT}_app"` instead. A `#` inside quotes is part of the value. Values may refer to variables, such as `APP_SCHEMA=${PROJECT}_app` or `MY_SCHEMAS=( $DATA_SCHEMA $LOGIC_SCHEMA $APP_SCHEMA )`, but they run no commands: command substitution (`$(…)`, backticks), the old arithmetic `$[…]` (`B=$[1+2]`, `B="$[Y]"`; write the value itself, `B=3`, or `\$[Y]` / `'$[Y]'` for the text), parameter transformations (`${NAME@P}`), indirect references (`${!NAME}`; the keys of an array, `${!X[@]}` and `${!X[*]}`, are allowed), array indexes, substring offsets and lengths that are not a plain number (`${X[Y]}`, `${X:Y}`, `${X:0:Y}`; write `${X[0]}`, `${X:1}` or `${X:0:3}`, and a negative offset in double quotes, `"${X: -1}"`), array elements whose explicit index is not a plain number of digits (`A=( [Y]=v )`, `A=( [$Y]=v )`, `A=( [i+1]=v )`, `A=( ["k"]=v )`, `A=( []=v )`, `A=( [-1]=v )`; write digits without a sign, also before a quoted value or with `+=`, `A=( [0]=v [12]="x" [13]+=y )`, or leave out the index), `;`, `&&`, `||`, `|`, redirects, `if`/`case`/function blocks and values spanning several lines are rejected.

```bash
# rejected                                      # write instead
DEPOT_PATH=$(pwd)/../depot                      DEPOT_PATH=/home/me/projects/depot
APP_SCHEMA="${PROJECT}"_app                     APP_SCHEMA="${PROJECT}_app"
PORTS=( [I]=8080 )                              PORTS=( [0]=8080 )
TIMEOUT=$[60*5]                                 TIMEOUT=300
if [[ $STAGE == prod ]]; then HOOK=prod; fi     HOOK=prod   # in the apply.env of the prod instance
```

A value that depends on the instance belongs in the `apply.env` of that instance, or in the environment of your pipeline. dbFlux reads the same files as plain `NAME=value` lines, so both tools see the same lines (dbFlux does not expand variables such as `${PROJECT}` or arrays).

!!! info

    You can always execute a bash script/command inside `.dbFLow` folder without arguments to show usage help.

### Generate Project

```bash
$ .dbFlow/setup.sh --generate <project_name>
```

You will be asked the following questions when creating the project:


| Question | Notes |
|----------|-------|
| Which **dbFlow** project type do you want to create? **==S==**ingle, **==M==**ulti or **==F==**lex [M] | This is the first question. Here you define the project mode. Default is **==M==**ulti . ( see: [project-types]) |
| When running release tests, what is your prefered branch name [build] | Later you have the possibility to run so called release tests (NightlyBuilds) . Here you determine the branch name for the tests. The default here is **build**. |
| Would you like to process changelogs during deployment [Y] | **dbFlow** offers the possibility to generate changlogs based on the commit messages. Here you activate this function. ( see: [changelog]) |
| What is the schema the changelog is processed with [schema_name] | If you want changelogs to be displayed within your application, you can specify the target schema here, with which the corresponding TemplateCode should be executed. ( see: [changelog]) |
| Enter database connections [localhost:1521/freepdb1] | Place your connection string like: host:port/service |
| Enter username of admin user (admin, sys, ...) [sys] | This user is responsible for all scripts inside `db/_setup` folder |
| Enter password for sys [leave blank and you will be asked for] | Nothing more to clarify. Password is written to apply.env which is mentioned in .gitignore. Passwords are saved base64 encoded, which is not encryption. When `apply.env` already has a stored password for this user, a blank answer keeps it. |
| Enter password for deployment_user (proxyuser: ?_depl) [leave blank and you will be asked for] | Nothing more to clarify. Password is written to apply.env which is mentioned in .gitignore. Passwords are saved base64 encoded, which is not encryption. When `apply.env` already has a stored password for this user, a blank answer keeps it. |
| Enter path to depot [_depot] | This is a relative path which points to the depot (artifactory) and is also mentioned in .gitignore (see: [depot])|
| Enter stage of this configuration mapped to branch (develop, test, master) [develop] | When importing the deployment, this setting assigns the database connection to the source branch |
| Do you wish to generate and install default tooling? (Logger, utPLSQL, teplsql, tapi) [Y] | Here you activate the initial installation of the different components/dependencies. These are placed in the `db/_setup/features` folder. There you can also place other features by yourself. If you don't need certain components, you can delete the corresponding file from the features folder (before running the actual installation)..
| Install with sql(cl) or sqlplus? [sqlplus] | Here you define which CLI **dbFlow** should use to execute the SQL scripts. |
| Enter path to place logfiles and artifacts into after installation? | After a successful and also after an unsuccessful installation, all log files are stored in the folder specified here. |
| Enter path to place logfiles into after installation? | You can define a path where the log files will be stored as well. This is useful when you have instance repos and want to have a history of your deployments near by the instance itself. |
| Enter application IDs (comma separated) you wish to use initialy (100,101,...) | Here you can already enter the application IDs that **dbFlow** should initially take care of |
| Enter restful Moduls (comma separated) you wish to use initialy (api,test,...) | Here you can already specify the REST modules that **dbFlow** should initially take care of |


  [changelog]: ../changelog/#configuration
  [project-types]: ../concept/#project-types
  [depot]: ../concept/#depot

After answering all the questions, your project structure is created with some SQL and bash files inside. You can now modifiy these files and / or put some files of your own into the corresponding folders.

#### Without wizard

Sometimes you want to have this questions and answers filled directly from the environment. In this case it is enough to specify the `--wizard` (`-w`) flag: it does **not** start the wizard, every answer is read from the `wiz_*` environment variables below.

```bash
$ .dbFlow/setup.sh --generate <project_name> --wizard
$ .dbFlow/setup.sh --generate <project_name> --wizard --envonly   # only build.env and apply.env
```

This is especially useful if you want to build such a project scripted via a CI/CD.

- The project name is always the one given with `--generate`. A `wiz_project_name` in the environment is ignored.
- `--envonly` (`-e`) decides whether only the environment files are written. An `env_only` variable in the environment is ignored.
- All variables and modes are checked before the first file is written. A missing required variable (the error names it) or an unknown mode exits with `1` and writes nothing. Set but empty counts as set, except for `wiz_project_mode`: an empty project mode is unknown.

The `wiz_*` variables are the public interface for generating a project non-interactively:

| Variable | Meaning | Default | Used by |
|----------|---------|---------|---------|
| `wiz_project_mode` | Project type: `S`, `M`, `F` or `SINGLE`, `MULTI`, `FLEX` (any case) (see: [project-types]). Must not be empty | **required** | all |
| `wiz_conn_mode` | Connection mode `SQLNET` or `REST`, `CONN_MODE` in `apply.env`. `REST` only works with `SINGLE` | `SQLNET` | all |
| `wiz_build_branch` | Branch for release tests, `BUILD_BRANCH` in `build.env` | **required** | all |
| `wiz_create_changelogs` | `Y` writes the changelog settings to `build.env` and copies the template to `reports/changelog` (see: [changelog]) | **required** | all |
| `wiz_chl_schema` | Schema the changelog is processed with, `CHANGELOG_SCHEMA` | SINGLE: `<project_name>`, MULTI/FLEX: `<project_name>_app` | `wiz_create_changelogs=Y` |
| `wiz_depot_path` | Path to the depot, `DEPOT_PATH` (see: [depot]) | **required** | all |
| `wiz_stage` | Stage this configuration is mapped to, `STAGE` | **required** | all |
| `wiz_sqlcli` | CLI that runs the SQL scripts, `sqlplus` or `sql`, `SQLCLI` | **required** | all |
| `wiz_logpath` | Path for logs and artifacts after installation, `LOG_PATH` | **required** | all |
| `wiz_clear_schema_on_init` | `YES` or `NO`, `CLEAR_SCHEMA_ON_INIT` | **required** | all |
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
| `wiz_rest_client_token` | Client token, `REST_CLIENT_TOKEN`, printed once by the rest_compile install script (`install.sql` or `install_no_oauth.sql`) on the first install; `exec rest_compile.rotate_client_token` creates a new one (see "Client token" in `scripts/setup/rest_compile/readme.md`). A token from the environment is never written | the token from `apply.env`, else a comment line | REST |

Example for a SINGLE project with SQLNET:

```bash
export wiz_project_mode=S wiz_build_branch=build wiz_create_changelogs=N \
       wiz_depot_path=_depot wiz_stage=develop wiz_sqlcli=sqlplus wiz_logpath=_log \
       wiz_clear_schema_on_init=NO \
       wiz_db_tns=localhost:1521/freepdb1 wiz_db_admin_user=sys wiz_db_app_user=demo
.dbFlow/setup.sh --generate demo --wizard
```

#### Just environment

This is especially important for instance directories. So if you assign a directory to a target stage, you can install the actual patch from depot and get the complete directory structure written to the current directory via this.

```bash
$ .dbFlow/setup.sh --generate <project_name> --envonly
```

### Copy Project

As an addition to the generation of a project with the `--envonly` option, one has the possibility to copy the configuration and the setup, so the foundation, into a new target directory.

```bash
$ .dbFlow/setup.sh --copyto <target-path>
```

This is useful when you want to make your target instance project ready. So after customizing the data connection in the `apply.env` in the target directory you can install all dependencies like schemas, features and workspaces in the target instance.

### Generating apply.env only

Mostly you will clone an existing dbFlow project and configure your environment to start working. In that case you just have to generate the apply.env file.

```bash
$ .dbFlow/setup.sh --apply
```

This will walk you through the wizard steps and outputs the file apply.env. So the fastest way to get into a dbFlow project would be the folloing snippet

```bash
# clone the repo recursive and change into it
$ git clone --recursive https://path-to-your-db-flow-project-where-dbFlow-is-already-installed.git your_project && cd your_project && .dbFLow/setup.sh --apply
```

#### Running it again

Running `--apply` (with or without `--wizard`) again in a project that already has an `apply.env` asks the same questions, with the current values as defaults. Values the wizard does not ask for are kept: `APP_OFFSET`, `TEAMS_WEBHOOK_URL`, `VAR_LIST`, and in REST mode `REST_PROXY` and `REST_CLIENT_TOKEN`. A value set in the environment wins over the one in `apply.env` (see [Environment overrides apply.env](deployment.md#environment-overrides-applyenv)) and is written to the new file, except a secret: `REST_CLIENT_TOKEN` is only written from `wiz_rest_client_token` or the previous `apply.env`, never from the environment. Variables older dbFlow versions wrote and nothing reads any more (`REST_APP_ID_MAP`, `DO_NOT_CLEAR_SCHEMA_ON_INIT`, `DB_PASSWORD`, `DB_ADMINUSER`, `USE_PROXY`, `APEX_USER`) are dropped. A value is kept for the connection mode chosen: switching from `REST` to `SQLNET` leaves out the `REST_*` lines, the client token included.

Stored passwords (`DB_APP_PWD`, `DB_ADMIN_PWD`) are kept too, as their line in the file (still encoded; a value like `${CI_SECRET}` stays a reference), as long as their user (`DB_APP_USER`, `DB_ADMIN_USER`) stays the same; the case of the user name does not matter. A blank answer to the password question keeps the stored password (the question then says `leave blank to keep the stored password`), and so does a `wiz_db_app_pwd` / `wiz_db_admin_pwd` that is unset or empty. A new password replaces it. To remove a stored password, set `DB_APP_PWD=` in `apply.env` by hand. A password from the environment is never written to `apply.env`, also not here; give it as `wiz_db_app_pwd` to have it written. Switching to `REST` drops both passwords.

Variables you added to `apply.env` yourself, for example the ones `VAR_LIST` hands to the hooks, are kept too. They are copied exactly as they are in the file (`NAME=value`, `export NAME=value`, one-line arrays, with their trailing comment), under `# Kept from the previous apply.env` at the end, even when the environment holds another value. Your own comment lines are not kept. An `apply.env` that holds anything but assignments and comments (see [Env files hold only assignments](#env-files-hold-only-assignments)) stops `setup.sh --apply` before it writes anything.

### REST targets: the rest_compile install script

With `CONN_MODE=REST` there is no `setup.sh --install`. The target needs the rest_compile package and its ORDS module instead, installed by hand (e.g. SQL Workshop > SQL Scripts > Upload), with the script of the project's mode:

| `REST_USES_OAUTH` | Script |
|-------------------|--------|
| `TRUE` (default) | `db/_setup/rest_compile/install.sql` |
| `FALSE` | `db/_setup/rest_compile/install_no_oauth.sql` |

`setup.sh --generate` copies only that script, plus `readme.md`, from `.dbFlow/scripts/setup/rest_compile/` to `db/_setup/rest_compile/`, because the upload dialog does not show the hidden `.dbFlow/` folder. The readme describes the installation and the client contract.

After updating the dbFlow submodule, or after changing `REST_USES_OAUTH`, refresh that copy:

```bash
$ .dbFlow/setup.sh --refresh-rest-setup
```

It rewrites `db/_setup/rest_compile/` from the submodule for the mode in `REST_USES_OAUTH` (from `apply.env`, or the environment, which wins) and removes the other mode's script. Commit the refreshed files and run the script again on each target to upgrade rest_compile. `apply.sh` warns, naming this command, when the copy is out of date (its `c_version` differs from the submodule's) or is the other mode's script; it never changes the copy itself. A target whose rest_compile reports an `api_level` below 4 stops every REST deployment, see [REST mode: API level check](deployment.md#rest-mode-api-level-check).

### REST mode: https only

`apply.sh` refuses `http://` REST URLs: when `REST_SQL_URL`, or with OAuth `REST_OAUTH_TOKEN_URL`, starts with `http://` (case ignored), it stops before the first request with an error naming `REST_ALLOW_HTTP`, because the client token and the OAuth credentials would go over the network unencrypted. There is no exception for `localhost`. For a local test instance without TLS, allow it explicitly:

| Variable | Values | Default |
|----------|--------|---------|
| `REST_ALLOW_HTTP` | `TRUE` allows `http://` REST URLs (case ignored), anything else refuses them | `FALSE` |

Set it in `apply.env` (the wizard does not ask for it, and `setup.sh --apply` keeps it as one of your own variables) or in the environment, which wins ([ADR 0002](adr/0002-environment-overrides-apply-env.md)). The client token and the `Authorization` headers reach `curl` on its standard input (`--config -`), never on its command line, so they do not show up in the process list.

### REST mode: secure operation

Whoever holds the REST credentials of a target can run any SQL in its schema. Before using REST mode for a shared or production target, read "Secure operation" in rest_compile's readme ([on GitHub](https://github.com/MaikMichel/dbFlow/blob/master/scripts/setup/rest_compile/readme.md#secure-operation), or `db/_setup/rest_compile/readme.md` in your project). It covers a dedicated deployment schema with minimal privileges, why OAuth is preferred, one OAuth client per pipeline, taking the module offline when you are not deploying, debug artefacts that may contain secrets, `http://` only with `REST_ALLOW_HTTP`, and what the request log records.

### Install Project

> When you fullfilled the steps in the previous section, you are ready to install the project with dependencies into your database

```bash
$ .dbFlow/setup.sh --install
```
> This will run all SQL and bash files inside the db/_setup directory.

If `DB_ADMIN_USER`, `DB_ADMIN_PWD` or `DB_APP_PWD` are not set, you are asked for them. In [CI mode](deployment.md#ci-mode) (no terminal, or `DBFLOW_JENKINS` set) `--install` stops instead and names the variable to set; it never falls back to `sys`.

For deployment or release purposes. This is the time to make all branches equal. So if you are on master and this your only branch, create a branch for each
deployment stage (develop, test, ...) or if you already did that, just merge these changes into your branches.

!!! warning "Important!"

    The installation will abort if the users already exist in the DB as a schema. Furthermore, during the installation of the standard features, it will ask in each case, if they already exist, whether they should be overwritten.
    You have the option to flag this with a step *force* by using `.dbFlow/setup.sh --install --force`. In this case, all target schemas and features are deleted before the actual installation in each case.


During the installation **dbFlow** will execute every SQL or bash file in alphabetical order. The sequence of folder will be:

1. tablespaces
1. directories
1. users
1. features
1. workspaces
1. acls

[How to make a release]: ../release