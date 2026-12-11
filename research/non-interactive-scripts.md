# Can dbFlow's scripts run fully non-interactively?

Research for #40 (parent map #36, feeds the Docker + GitHub Actions test harness in #45).

- Sources: the scripts themselves on `develop` @ `e69741c`. Every `file:line` below refers to that commit.
- Method: grep for `read`, `select`, `ask4pwd`, `stty`, `ask_step`, `check_remind_me`, `DBFLOW_*`, `git` calls and `uname` branches, then read each hit in context. `setup.sh --generate` was also run for real (macOS, bash 3.2, `stdin </dev/null`, no TTY) for SINGLE/MULTI/FLEX x SQLNET, SINGLE x REST and MULTI x REST. Runs that hit the database (`--install`, `build`, `apply`, `release`) were not run; those findings come from reading the code only.

## TL;DR

**Yes, with caveats.** Every script can run without a keyboard if the harness:

1. Generates projects with **`setup.sh -g <name> -w`** (`-w`/`--wizard` means "*skip* the wizard"), with **all lowercase `wiz_*` variables exported, plus `env_only=NO`**. That works today for all 5 mode combinations (verified). Passing answers to the interactive wizard on stdin only works for REST. SQLNET always hits `ask4pwd`, and that needs a TTY (see G1).
2. Writes the passwords **into `apply.env`** (the wizard does this when `wiz_db_app_pwd` / `wiz_db_admin_pwd` are set). An exported `DB_APP_PWD` is not enough: each script sources `apply.env` *after* the environment, and a blank `DB_APP_PWD=` line clears it (see G2).
3. Exports **`DBFLOW_JENKINS=1`** for `build.sh` and `apply.sh`, and does not use `apply.sh -s/--stepwise`.
4. Keeps `REMIND_ME=""` in `build.env` (the generated default) and does not reuse version tags in `release.sh`.
5. Sets `GIT_TERMINAL_PROMPT=0`, `GIT_MERGE_AUTOEDIT=no`, `GIT_PAGER=cat` and a git identity, and gives `release.sh` a reachable `origin` (a local bare repo is enough).

Without a TTY, an unanswered `read` gets EOF. `lib.sh:9` sets `errexit`, so EOF makes the script **exit non-zero (abort)** instead of hanging. `ask4pwd` also aborts, because `stty` fails. This fail-fast behavior is good for CI, as long as stdin is not a TTY that nobody types into. So do not use `docker run -t` without input.

## How the scripts read input

| Helper | Where | Behavior without a TTY |
|---|---|---|
| `ask4pwd` | `lib.sh:62-98` | Calls `stty -echo` (`lib.sh:71`). Without a TTY, `stty` fails ("stdin isn't a terminal"). Because of `set -o errexit` (`lib.sh:9`), **the script exits 1**. This was observed when piping answers into `setup.sh -g` for SQLNET. It cannot be fed from a pipe. |
| `read -r -p ... -n 1` (y/n confirms) | many places, see below | Reads stdin. A pipe works (`echo y \|`). On EOF, `read` returns 1 and `errexit` aborts. |
| `read -r -p ...` (wizard) | `setup.sh:644-800` | Reads stdin. An empty line takes the default shown in `[...]`. The defaults come from uppercase env vars and the sourced `build.env`/`apply.env`. |
| `select` | `setup.sh:1245` | Reads a number from stdin. A pipe works. |
| `check_remind_me` | `lib.sh:629-638` | y/n prompt, but only if `REMIND_ME` is not empty. |
| `ask_step` | `apply.sh:2329-2337` | y/n prompt, but only with `--stepwise`. |

`DBFLOW_JENKINS` (any non-empty value) is checked in exactly four places: `build.sh:1274`, `build.sh:1303`, `apply.sh:1251` and `apply.sh:1268`. It is **not** checked by `ask4pwd`, `check_remind_me`, `ask_step`, `release.sh` or `setup.sh`.

## Inventory of interactive points

Mode column: S/M/F = SINGLE/MULTI/FLEX, SQ = SQLNET, R = REST (always SINGLE).

### setup.sh `--generate <name>` (wizard, the default)

All prompts are in `wizard()` and are skipped entirely by `-w/--wizard` (`setup.sh:1411-1414`). With `-w`, `generate()` reads the lowercase `wiz_*` variables straight from the environment (see "Recipe").

| file:line | Prompt | Fires when | Default from (empty answer) | Skip |
|---|---|---|---|---|
| setup.sh:644 | connection mode | always | `CONN_MODE` or `SQLNET` | `-w` + `wiz_conn_mode` |
| setup.sh:658 | project type S/M/F | SQ only (R is fixed to S, `:653`) | `PROJECT_MODE` or `M` | `-w` + `wiz_project_mode` |
| setup.sh:663 | build branch | always | `BUILD_BRANCH` or `build` | `wiz_build_branch` |
| setup.sh:671 | process changelogs? | always | `Y` if `CHANGELOG_SCHEMA` is set, else `N` | `wiz_create_changelogs` |
| setup.sh:680 / :684 | changelog schema | answer Y and F / M (S uses the project name) | `CHANGELOG_SCHEMA` or `<name>_app` | `wiz_chl_schema` |
| setup.sh:692 | DB_TNS | SQ | `DB_TNS` or `localhost:1521/freepdb1` | `wiz_db_tns` |
| setup.sh:696 | admin user | SQ | `DB_ADMIN_USER` or `sys` | `wiz_db_admin_user` |
| **setup.sh:699** | **admin password (`ask4pwd`)** | **SQ, always** | blank is allowed, but a TTY is required | `wiz_db_admin_pwd` (only with `-w`) |
| **setup.sh:706 / :709** | **deploy user password (`ask4pwd`)** | **SQ, always (M/F: proxy user `<name>_depl`; S: `<name>`)** | blank is allowed, but a TTY is required | `wiz_db_app_pwd` (only with `-w`) |
| (none) | deploy user name | never asked | `DB_APP_USER` or `<name>_depl` / `<name>` | `wiz_db_app_user` |
| setup.sh:722 | REST workspace | R | `REST_WORKSPACE`, `WORKSPACE` or the name | `wiz_rest_workspace` |
| setup.sh:726 | REST app schema | R | `REST_APP_SCHEMA`, `APP_SCHEMA` or the name | `wiz_rest_app_schema` |
| setup.sh:731 | REST URL prefix | R | derived from `REST_SQL_URL` / `REST_OAUTH_TOKEN_URL` (`:353`) | `wiz_rest_sql_url` + `wiz_rest_oauth_token_url` |
| setup.sh:743 | OAuth Basic B64 | R | `REST_OAUTH_BASIC_B64` | `wiz_rest_oauth_basic_b64` |
| setup.sh:747 | uses OAuth? | R | `REST_USES_OAUTH` or `TRUE` | `wiz_rest_uses_oauth` |
| setup.sh:759 / :762 | APP_ID_MAP | always | `APP_ID_MAP` or discovered from `apex/` (`:336`) | `wiz_app_id_map` |
| setup.sh:767 | depot path | always | `DEPOT_PATH` or `_depot` | `wiz_depot_path` |
| setup.sh:771 | stage | always | `STAGE` or `develop` | `wiz_stage` |
| setup.sh:775 | sqlcli | always | `SQLCLI` or `sqlplus` | `wiz_sqlcli` |
| setup.sh:779 | log path | always | `LOG_PATH` or `_logs` | `wiz_logpath` |
| setup.sh:783 | clear schema on init | always | `CLEAR_SCHEMA_ON_INIT` or `NO` | `wiz_clear_schema_on_init` |
| setup.sh:789 | install default tooling? | not `--envonly` | `Y` | `wiz_with_tools` |
| setup.sh:795 | APEX app ids | not `--envonly`, S/M (not F) | empty | `wiz_apex_ids` |
| setup.sh:799 | REST modules | not `--envonly`, S/M (not F) | empty | `wiz_rest_modules` |

What this means:

- **SINGLE x REST** has no `ask4pwd` on its path. `yes '' | .dbFlow/setup.sh -g demo` (or a fixed answer stream), with uppercase env vars as the defaults, works without a TTY. This was verified: rc=0 and the full tree was created.
- **SQLNET (S/M/F)** always runs two `ask4pwd` calls. Piped answers abort at `setup.sh:699` with `stty: stdin isn't a terminal`, exit 1 (observed). A pseudo-TTY (`script`, `expect`) gets past it, but feeding a fixed answer stream was timing-sensitive in testing. Use `-w`.

### setup.sh `--apply` (write `apply.env` for an existing project)

`setup.sh:1458-1465` runs `wizard <PROJECT> <envonly> YES`, which uses the same prompts as above minus project type, build branch, changelogs and tooling/app ids. Skip it with `-a -w` and export `wiz_db_tns wiz_db_app_user wiz_db_admin_user wiz_depot_path wiz_stage wiz_sqlcli wiz_logpath wiz_clear_schema_on_init` (SQ), or the `wiz_rest_*` set (R). Optionally set `wiz_db_app_pwd`/`wiz_db_admin_pwd`. Verified: rc=0.

### setup.sh `--install [-f]` (SQ only; REST exits 1 at `setup.sh:409-413`)

| file:line | Prompt | Fires when | Skip |
|---|---|---|---|
| setup.sh:419 | admin user | `DB_ADMIN_USER` empty | set it in `apply.env` or the env |
| setup.sh:428 | admin password (`ask4pwd`, TTY) | `DB_ADMIN_PWD` empty after `apply.env` is sourced | put it in `apply.env` (see G2) |
| setup.sh:433 | app password (`ask4pwd`, TTY) | `DB_APP_PWD` empty after `apply.env` is sourced | put it in `apply.env` |
| setup.sh:441-447 | (none, exits 1) | a schema or workspace already exists and there is no `-f` | pass `-f` |
| scripts/setup/features/install_{logger,tapi,teplsql,utplsql}.sh:~31 | admin user `read` | `DB_ADMIN_USER` empty | as above |
| same files, ~:41 | admin password `ask4pwd` | password empty (it is passed as `$2` by `setup.sh:474`) | as above |
| same files, ~:63-66 | "already installed, reinstall? [Y]" | feature schema exists and the script was called without `-f` | `--install -f` (passes `YES` as `$1`) |

The feature installers also need **internet access** (`curl` to GitHub releases plus `unzip`) at `install_*.sh:21-26`. If the harness should not depend on GitHub, set `wiz_with_tools=N`.

### setup.sh `--add_workspace <ws>` / `--add_schema <s>` (FLEX helpers)

| file:line | Prompt | Fires when | Skip |
|---|---|---|---|
| setup.sh:1245 | `select` of the schema folder under `apex/` | FLEX and more than one folder in `apex/` | **none**. A pipe works (`echo 1 \|`). See G5. |

`--add_workspace` exits 1 if `apex/` is empty (`setup.sh:1231-1235`). A freshly generated FLEX project has an empty `apex/`, so run `--add_schema` first. `--add_schema` has no prompts.

### build.sh

| file:line | Prompt / side effect | Fires when | Skip |
|---|---|---|---|
| build.sh:1274-1298 | `git pull/add/commit/push` inside `$DEPOT_PATH` | depot is a git repo with a remote and has changes | `DBFLOW_JENKINS` |
| build.sh:1303-1326, **:1313 `read -r modus`** | "commit, tag and push new version?" | current branch is `master` or `main` | `DBFLOW_JENKINS` or `DBFLOW_RELEASE_IS_RUNNUNG` (sic). On EOF, `read` aborts the script *after* the artifact was built. |
| build.sh:1254-1267 | `git push`, `git tag -a`, `git push origin tag` | only if the prompt above is answered Y | (as above) |
| build.sh:1339 | runs `apply.sh` | `-a/--apply` | see apply.sh |

There are no password prompts. `build.sh` sources `apply.env` (`:55`) only for `DEPOT_PATH` and runs `validate_passes`, which **rewrites `apply.env`** with base64-encoded passwords (`lib.sh:582-626`). The file must be writable.

### apply.sh

| file:line | Prompt | Fires when | Skip |
|---|---|---|---|
| apply.sh:1252 | "Version mismatch, proceed?" | `dbFlow_<mode>_<ver>.version` differs from `.dbFlow/CHANGELOG.md` | `DBFLOW_JENKINS` |
| apply.sh:1271 | "CI/CD not set, proceed?" | `--init` and the version is not `install` | `DBFLOW_JENKINS` |
| **apply.sh:1384** | deploy user password (`ask4pwd`, TTY) | `CONN_MODE=SQLNET` and `DB_APP_PWD` empty after `apply.env` is sourced | put it in `apply.env`. **`DBFLOW_JENKINS` does not skip it**, and neither does `DBFLOW_<schema>_PWD` (see G2/G3). |
| apply.sh:2331 (`ask_step`, 11 call sites `:1471, :1512, :2370-2427`) | step confirmation | `-s/--stepwise` | do not pass `-s` |

With REST (`CONN_MODE=REST`) there are no password prompts. Auth uses `REST_OAUTH_BASIC_B64` or `REST_CLIENT_TOKEN` from `apply.env`, and needs `curl`, `jq` and `zip` (`apply.sh:134, 191, 457`).

### release.sh

| file:line | Prompt | Fires when | Skip |
|---|---|---|---|
| release.sh:488 → lib.sh:631 | "Remind me detected, proceed?" | `REMIND_ME` in `build.env` is not empty | keep `REMIND_ME=""`. **No env/flag override** (G4). |
| release.sh:442 | "Tag exists on another commit, recreate?" | `--version X` where tag `X` exists and points elsewhere | **none**. Avoid reused tags or pipe `y`. (G4) |
| release.sh:168-277 | `git checkout/pull/merge/push`, `git tag`, `git push origin --delete` | always (`git push`/tag only when there is no `--build`) | `GIT_TERMINAL_PROMPT=0`. The target needs an upstream (`:397`). Merges need a git identity. |
| release.sh:232, :245, :254 → build.sh | nested builds | always | the `--patch` build gets `DBFLOW_RELEASE_IS_RUNNUNG`. The two **`--init` builds do not** (`:232`, `:254`), so on `master`/`main` they reach `build.sh:1313` unless `DBFLOW_JENKINS` is set. In practice they run on `BUILD_BRANCH`/the target branch. |
| release.sh:296-300 → apply.sh | nested applies | `-a <folder>` | `DBFLOW_JENKINS` (needed for `--init`) and passwords in the target `apply.env` |
| release.sh:286-293 | `git -C .dbFlow checkout/pull` in the apply folder | `-a <folder>` and the folder has a `.dbFlow` | network access to the dbFlow remote |

`release.sh` redirects stdout to `tee` (`:18`), so stdout is never a TTY. That is why git does not open a merge editor here, but set `GIT_MERGE_AUTOEDIT=no` anyway.

### genchlog.sh

No prompts. It reads git history only and needs at least one tag or commit (`genchlog.sh:62`). It is called from `build.sh:1178`.

## Gaps (no way to skip today)

- **G1. Wizard passwords need a TTY.** On SQLNET, `setup.sh -g` without `-w` always calls `ask4pwd` twice (`setup.sh:699, 706/709`). There is no env var for it, and `stty` under `errexit` kills the script when there is no TTY. The workaround is `-w` with `wiz_*` vars, or `expect`/`script`. A possible fix: make `ask4pwd` return empty (or read a line) when `! [ -t 0 ]`, and/or use `DB_ADMIN_PWD`/`DB_APP_PWD` from the env as the default.
- **G2. `apply.env` overrides env passwords.** All four scripts source `apply.env` after the environment (`setup.sh:59`, `build.sh:55`, `apply.sh:44`, and the feature installers). A generated `DB_APP_PWD=` line clears an exported `DB_APP_PWD`. Then `apply.sh:1384`, `setup.sh:428/433` and `install_*.sh:41` fall into `ask4pwd` (G1). The workaround is to write the passwords into `apply.env` (via `wiz_db_*_pwd`). A possible fix: `DB_APP_PWD=${DB_APP_PWD:-}`-style lines, or source `apply.env` before honouring the env.
- **G3. `DBFLOW_<schema>_PWD` does not prevent the prompt.** `get_connect_string` uses it (`lib.sh:203-206`), but `read_db_pass` only looks at `DB_APP_PWD` (`apply.sh:1382-1383`). So it still prompts.
- **G4. No CI override for `release.sh` prompts.** `check_remind_me` (`lib.sh:630`) and the tag-exists confirm (`release.sh:442`) ignore `DBFLOW_JENKINS`. They can only be avoided through config and data, or answered with a pipe.
- **G5. `select` in `--add_workspace`** (`setup.sh:1245`) has no flag to name the schema folder. A pipe works.
- **G6. `-w` traps (these work, but are surprising):**
  - Without the wizard, `env_only` is never set, because only `wizard()` sets it (`setup.sh:629`). `generate()` then skips **all directory creation** (`:977-992`, `:1104-1186`) and still exits 0. Verified: only `build.env`, `apply.env` and `readme.md` were written. Export `env_only=NO`.
  - `-e/--envonly` is **ignored** with `-w`, for the same reason. Export `env_only=YES` instead.
  - The `<project-name>` argument is ignored with `-w`. `wiz_project_name` must be exported and match. If it is missing, the script fails with "Not all vars set", exit 1.
  - The flag name is inverted: `--wizard` means *no* wizard (`setup.sh:20`, `docs/setup.md:135-143`). The docs do not list the required `wiz_*` names.
- **G7. `apply.sh -s/--stepwise`** has no override (by design).

## Recipe: generate every mode without a keyboard (verified, rc=0)

```bash
common=(wiz_project_name=demo env_only=NO wiz_build_branch=build wiz_create_changelogs=N
        wiz_depot_path=_depot wiz_stage=develop wiz_sqlcli=sqlplus wiz_logpath=_logs
        wiz_clear_schema_on_init=NO wiz_with_tools=N wiz_apex_ids=100,101 wiz_rest_modules=api)
sqlnet=(wiz_conn_mode=SQLNET wiz_db_tns=db:1521/freepdb1 wiz_db_admin_user=sys
        wiz_db_admin_pwd=oracle wiz_db_app_pwd=secret)

env "${common[@]}" "${sqlnet[@]}" wiz_project_mode=S wiz_db_app_user=demo      .dbFlow/setup.sh -g demo -w </dev/null
env "${common[@]}" "${sqlnet[@]}" wiz_project_mode=M wiz_db_app_user=demo_depl .dbFlow/setup.sh -g demo -w </dev/null
env "${common[@]}" "${sqlnet[@]}" wiz_project_mode=F wiz_db_app_user=demo_depl .dbFlow/setup.sh -g demo -w </dev/null
env "${common[@]}" wiz_project_mode=S wiz_conn_mode=REST \
    wiz_rest_workspace=DEMO wiz_rest_app_schema=DEMO wiz_rest_oauth_basic_b64=... \
    wiz_rest_sql_url=https://host/ords/DEMO/dbflow/deploy \
    wiz_rest_oauth_token_url=https://host/ords/oauth/token  .dbFlow/setup.sh -g demo -w </dev/null
# optional: wiz_chl_schema, wiz_app_id_map, wiz_rest_uses_oauth (default TRUE)
```

MULTI x REST is rejected by `ensure_rest_single_mode`, with exit 1 and "CONN_MODE=REST is only supported when PROJECT_MODE=SINGLE". This is useful as a negative test.

For everything after generation: `export DBFLOW_JENKINS=1 GIT_TERMINAL_PROMPT=0 GIT_MERGE_AUTOEDIT=no GIT_PAGER=cat`, configure `git config user.name/user.email`, run with `</dev/null`, and never pass `-s` to `apply.sh`.

## TTY and platform assumptions (macOS vs GNU)

- **TTY:** only `ask4pwd` (`lib.sh:71, 96`) needs one. Everything else reads plain stdin. `release.sh` and the log sections of `build.sh`/`apply.sh` reroute stdout through `tee` (`release.sh:18`, `build.sh:358`, `apply.sh:1031`, `setup.sh:144`).
- **`build.sh:440-489, 545, 568, 577`:** on Darwin it uses `rsync -R`; otherwise it uses **GNU `cp --parents`**. BusyBox/Alpine `cp` has no `--parents`, so use a Debian/Ubuntu/Oracle Linux image.
- **`apply.sh:1862-1867`:** on non-Darwin it uses **`grep -oP`** (PCRE). BusyBox grep lacks `-P`, so GNU grep is needed.
- **`lib.sh:461-465`:** base64 uses `openssl base64` on Darwin and **`base64 -w 1000`** (GNU) otherwise.
- **`lib.sh:589, 601, 621` (`validate_passes`):** GNU `base64` wraps at 76 columns, so passwords longer than ~56 bytes would produce a multi-line value and break the `sed` write-back into `apply.env`.
- **`apply.sh:332, 393`:** `realpath` (REST path). Needs coreutils, or macOS 13 or later.
- **`apply.sh:1350`:** `declare -A` needs **bash 4 or later**, but only with `--redolog`. macOS `/bin/bash` is 3.2. Every other path ran fine on 3.2 in the `setup.sh` tests.
- **`lib.sh:224-227`:** exports `LANG=de_DE.utf8` and `NLS_LANG=GERMAN_GERMANY.AL32UTF8`. Minimal containers lack that locale, which gives `setlocale` warnings but is not fatal. Install `locales` or accept the noise.
- **`setup.sh:1152, 1165`:** `sed 's/,/\n/g'`. GNU and current macOS sed both handle it (checked on macOS 27).
- **Required tools per mode:** all modes need `git`, `tar` and `sed`/`awk`. SQLNET also needs `sqlplus` or `sql` on the PATH. REST needs `curl`, `jq` and `zip`. `--install` with tooling needs `curl` and `unzip` plus internet access.
- **Secret leak in logs:** `check_admin_connection` prints `user/password@tns` on failure (`lib.sh:286`). Use throwaway credentials in CI.
