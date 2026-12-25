# Migrating

## Upgrading to 4.0.0

This applies when you upgrade from any 3.3.x. Update the submodule as described in [Basic adjustments](#basic-adjustments), then go through the points below, in this order.

| Check | Affects you if |
|---|---|
| [1. Schema clearing](#1-schema-clearing-is-opt-in) | you use init deployments, for example in nightly builds |
| [2. Errors stop a deployment](#2-a-deployment-stops-on-the-first-sql-error) | always |
| [3. SINGLE connections](#3-single-always-connects-as-db_app_user) | your project mode is `SINGLE` and `DB_APP_USER` is not the schema itself |
| [4. Scripted setup](#4-scripted-setupsh-input) | a script answers the questions of `setup.sh` |
| [5. genchlog.sh](#5-genchlogsh-prints-to-stdout) | a script of yours calls `genchlog.sh` |
| [Also check](#also-check) | always |
| [dbFlux](#if-you-use-dbflux) | you use dbFlux 5.7.1 or older |

### 1. Schema clearing is opt-in

- **What changed:** `apply.sh --init` clears the schemas only with `CLEAR_SCHEMA_ON_INIT=YES` (uppercase). Up to 3.3.x every init deployment cleared them.
- **Who is affected:** everyone who relies on an init deployment starting on empty schemas, such as nightly builds.
- **What to do:** set it in the `apply.env` of every instance that may be cleared, and nowhere else. See [Schema clearing](deployment.md#schema-clearing).

```bash
# apply.env of the build instance
CLEAR_SCHEMA_ON_INIT=YES
```

### 2. A deployment stops on the first SQL error

- **What changed:** a failing schema clearing, install file or hook file, and in REST mode any answer other than `success:true`, now stop the deployment with a non-zero exit and record it as a failure ([ADR 0004](adr/0004-stop-on-errors-not-on-compile-errors.md)). Objects created with compilation errors are still only a warning.
- **Who is affected:** pipelines that went green despite errors in the log now go red.
- **What to do:** read the logs of your last deployments for errors that were ignored. Grant FLASHBACK ARCHIVE ADMINISTER where tables are flashback-archived, and drop AQ queue tables by hand before an init (see [Schema clearing](deployment.md#schema-clearing)). A hook that should go on after an error must set `WHENEVER SQLERROR CONTINUE` itself.

### 3. SINGLE always connects as `DB_APP_USER`

- **What changed:** in SINGLE mode the folder under `db/` is only a label. dbFlow connects as `DB_APP_USER`, never by proxy, and ignores `DBFLOW_<schema>_PWD` ([ADR 0007](adr/0007-single-connects-as-db-app-user.md)). dbFlux uses the same rule from version 6.0.0 on (see [If you use dbFlux](#if-you-use-dbflux)).
- **Who is affected:** SINGLE projects whose `DB_APP_USER` is a separate deploy user that connected through to the schema by proxy. Such a setup would now deploy into the deploy user's own schema, so `apply.sh` and `exec-sql.sh` stop with exit 2 when `DB_APP_USER` may still connect through to a user named like the folder.
- **What to do:** set `DB_APP_USER` to the schema owner and use its password, or switch the project to `PROJECT_MODE=MULTI` to keep the proxy. See the [FAQ](faq.md#single-schema-folder-differs-from-db_app_user-and-db_app_user-may-still-connect-through-to-it).

### 4. Scripted `setup.sh` input

- **What changed:** the wizard asks in a new order (the connection mode first), and answers piped into it are not supported.
- **Who is affected:** scripts that fed answers to `setup.sh --generate` or `setup.sh --apply` on stdin.
- **What to do:** export the `wiz_*` variables and run `setup.sh -g <name> -w` (see [Without the wizard](setup.md#without-wizard) and [Running in CI](deployment.md#running-in-ci)).

### 5. `genchlog.sh` prints to stdout

- **What changed:** `genchlog.sh` prints the changelog to stdout unless `--file` is given, in a new Markdown layout.
- **Who is affected:** only scripts that call `genchlog.sh` directly. `build.sh` passes `--file`.
- **What to do:** add `--file <name>.md` to your call, and check whatever reads the file against the new layout.

### Also check

- With `APP_OFFSET`, the exported application alias is kept when it is free on the instance; there is no forced `<id>_<offset>` alias any more.
- A wrong workspace or parsing schema assignment of an APEX import now stops the deployment with exit 2 before anything changes (see [APEX import targets](deployment.md#apex-import-targets)).
- Files in a schema's own `db/<schema>/.hooks/pre/init` and `db/<schema>/.hooks/pre/patch` now run, in their mode, after `db/<schema>/.hooks/pre`. Before, dbFlow ignored them. The global `.hooks/pre/<mode>` and `db/.hooks/pre/<mode>` folders ran already in 3.3.
- `build.env` and `apply.env` may only assign values to variables ([What is allowed in the settings files](setup.md#env-files-hold-only-assignments)): a command in either file stops every script.
- Older versions of the `setup.sh` wizard offered an `APP_ID_MAP` built from the `apex/f*` folders, e.g. `APP_ID_MAP="100:100,200:200"`. If you accepted it, this identity map is still in your `apply.env`, and while it is set `APP_OFFSET` is ignored. Remove such a line by hand; the wizard no longer writes it.

### If you use dbFlux

dbFlux 5.7.1 and older are not fully compatible with dbFlow 4.0.0. Update dbFlux to 6.0.0 as soon as it is available (REST mode needs it anyway). Until then:

- In SINGLE projects, dbFlux 5.7.1 still connects by proxy (`DB_APP_USER[folder]`) when the `db/` folder name differs from `DB_APP_USER`, and it still prefers a stored schema password, while dbFlow 4.0.0 always connects as `DB_APP_USER`. Keep the folder name equal to `DB_APP_USER` (and remove `dbFlux_<SCHEMA>_PWD` secrets) so editor and deployment target the same schema.
- An `apply.env` written by "dbFlux: Convert to dbFlow" may contain unquoted special characters that dbFlow 4.0.0 now rejects, which stops every script, `setup.sh --apply` too. Move the file away (`mv apply.env apply.env.old`), run `.dbFlow/setup.sh --apply` and enter the values again.

Schema clearing, error handling and deployment behaviour of dbFlow itself don't depend on the dbFlux version.

### If you used REST mode before 4.0.0

REST mode was not part of a 3.3.x release. If you used it from the development branch, upgrade every REST target (see [Upgrading rest_compile](rest-mode.md#upgrading-rest_compile)):

- `REST_CLIENT_TOKEN` is required in both modes. It is now a random secret the install script prints once; put the printed value into `apply.env` (see [Installing rest_compile](rest-mode.md#installing-rest_compile)).
- rest_compile must report API level 4 or higher, or `apply.sh` stops before deploying: run `.dbFlow/setup.sh --refresh-rest-setup` and the refreshed install script on the target.
- The install script recreates `rest_compile_logs`; earlier rows are lost.

## Basic adjustments

To move a project to a new version of dbFlow:

1. Update the submodule:

    ```bash
    git -C .dbFlow fetch --tags
    git -C .dbFlow checkout 4.0.0
    ```

2. Make the changes described on this page.

!!! info "Start at the production branch"

    Make the changes on `master` and merge them down through the stages to `develop`. Then they are not part of the next patch. For example, with the stages `uac` and `test`:

    ```bash
    # on master, after the changes
    git add .
    git commit -m "migrating to the new dbFlow version"
    git push

    git checkout uac
    git merge master
    git push

    git checkout test
    git merge uac
    git push

    git checkout develop
    git merge test
    git push
    ```

## Older versions { #you-need-to-look-at }

### From 3.2.0 to 3.3.0 { #following-changes-in-directory-structure-from-320-stable-to-330 }

<span id="sequence-in-processing-the-folders-in-version-330"></span>

- **`base` runs before `init`**, in `ddl` as well as in `dml`. Files in `base` must not depend on files in `init`. If the data in one file depends on another file, use prefixes such as `010_`, because the files run in alphabetical order.
- **Synonyms have their own folders**, `synonyms/private` and `synonyms/public`. You no longer have to put them into `ddl`.

### From 0.9.8 to 1.0.0: folders { #following-changes-in-directory-structure-from-098-stable-to-100 }

| Old | New |
|---|---|
| `tables_ddl` | `tables/tables_ddl` |
| `ddl/pre`, `ddl/post` | `ddl/patch/pre`, `ddl/patch/post` |
| `dml/pre`, `dml/post` | `dml/patch/pre`, `dml/patch/post` |
| `source` | `sources` |

### From 0.9.8 to 1.0.0: build.env { #following-changes-in-buildenv-from-098-stable-to-100-have-to-be-done }

Add these variables to `build.env`:

```bash
# SINGLE, MULTI or FLEX
PROJECT_MODE=MULTI

# the branch for release tests, if you use release.sh --build
BUILD_BRANCH=build
```

If you use changelogs, add these too. [Configuration](configuration.md#buildenv) explains them:

```bash
CHANGELOG_SCHEMA=schema_name
INTENT_PREFIXES=( Feat Fix )
INTENT_NAMES=( Features Fixes )
INTENT_ELSE="Others"
TICKET_MATCH="[A-Z]\+-[0-9]\+"
TICKET_URL="https://url-to-your-issue-tracker-like-jira/browse"
```
