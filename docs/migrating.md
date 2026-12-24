# Migrating

## Upgrading to 4.0.0

This applies when you upgrade from any 3.3.x. Update the submodule as described in [Basic adjustments](#basic-adjustments), then go through the points below, in this order.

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
- **What to do:** export the `wiz_*` variables and run `setup.sh -g <name> -w` (see [Without wizard](setup.md#without-wizard) and [Running in CI](deployment.md#running-in-ci)).

### 5. `genchlog.sh` prints to stdout

- **What changed:** `genchlog.sh` prints the changelog to stdout unless `--file` is given, in a new Markdown layout.
- **Who is affected:** only scripts that call `genchlog.sh` directly. `build.sh` passes `--file`.
- **What to do:** add `--file <name>.md` to your call, and check whatever reads the file against the new layout.

### Also check

- With `APP_OFFSET`, the exported application alias is kept when it is free on the instance; there is no forced `<id>_<offset>` alias any more.
- A wrong workspace or parsing schema assignment of an APEX import now stops the deployment with exit 2 before anything changes (see [APEX import targets](deployment.md#apex-import-targets)).
- Files in a schema's own `db/<schema>/.hooks/pre/init` and `db/<schema>/.hooks/pre/patch` now run, in their mode, after `db/<schema>/.hooks/pre`. Before, dbFlow ignored them. The global `.hooks/pre/<mode>` and `db/.hooks/pre/<mode>` folders ran already in 3.3.
- `build.env` and `apply.env` may only assign values to variables ([Env files hold only assignments](setup.md#env-files-hold-only-assignments)): a command in either file stops every script.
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

If you want to migrate from an old version to a new version, you have to do the following steps

1. pull the current dbFlow version from github
2. Adjust the directory structure from top to bottom

!!! info "Important"

    This means that you have to make the changes in the master branch and merge them through the stage branches to the development branch. This way, there is no new delta to be imported for these adjustments in the next release.

    ```shell
      # after the changes
      $...@master: git commit -m "migrating dbFlow new structure"
      $...@master: git push

      # checkout user acceptence stage
      $...@master: git checkout uac
      $...@uac: git merge master
      $...@uac: git push

      # checkout user test stage
      $...@uac: git checkout test
      $...@test: git merge uac
      $...@test: git push

      # checkout user development stage
      $...@test: git checkout develop
      $...@develop: git merge test
      $...@develop: git push

    ```

## You need to look at

### Sequence in processing the folders in version 3.3.0

- This is the first release which will handle the content of the `base` folder before the `init` folder
> So you have to check the dependency on underlying files not to depent on files running inside `init` folder




### Following changes in directory structure from 0.9.8 - stable to 1.0.0

1. The folder `tables_ddl` becomes a subfolder of the folder `tables`.
2. The directories `dml/pre` and `dml/post`, and `ddl/pre` and `ddl/post` become:
    `dml/patch/pre` and `dml/patch/post`, and `ddl/patch/pre` and `ddl/patch/post`.
3. In old versions there was the folder `source`. This is treated as plural now and must be renamed to `sources`.


### Following changes in build.env from 0.9.8 - stable to 1.0.0 have to be done

1. You have to store project mode inside build.env
  ```shell
    # Following values are valid: SINGLE, MULTI or FLEX
    PROJECT_MODE=MULTI
  ```
2. When you want to use release.sh for nightlybuild, you have to name the build branch
  ```shell
    # Name of the branch, where release tests are build
    BUILD_BRANCH=build
  ```

3. When you are using the generate changelog feature you have to adjust the following vars
  ```shell
    # Generate a changelog with these settings
    # When template.sql file found in reports/changelog then it will be
    # executed on apply with the CHANGELOG_SCHEMA .
    # The changelog itself is structured using INTENT_PREFIXES to look
    # for in commits and to place them in corresponding INTENT_NAMES inside
    # the file itself. You can define a regexp in TICKET_MATCH to look for
    # keys to link directly to your ticketsystem using TICKET_URL
    CHANGELOG_SCHEMA=schema_name
    INTENT_PREFIXES=( Feat Fix )
    INTENT_NAMES=( Features Fixes )
    INTENT_ELSE="Others"
    TICKET_MATCH="[A-Z]\+-[0-9]\+"
    TICKET_URL="https://url-to-your-issue-tracker-like-jira/browse"    
  ```

### Following changes in directory structure from 3.2.0 - stable to 3.3.0

1. The Folder `dml/base` is now executed prior `dml/init`. Files inside base directory are meant to run each time they are touched. If there is data depending on other data, you should provide a prefix to the files. Because all file are run in order.
2. You have now the option to place synonyms in specific folders `synonyms/private` and `synoynms/public`. So you do not have to put them as ddl files anymore.
