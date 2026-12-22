# dbFlow tests

## Unit tests

Plain bash, no database needed:

```bash
bash tests/unit/ci_mode.test.sh
bash tests/unit/single_db_app_user.test.sh
bash tests/unit/test_images.test.sh
bash tests/unit/stop_on_errors.test.sh
bash tests/unit/env_overrides.test.sh
bash tests/unit/skip_app_pwd_prompt.test.sh
bash tests/unit/generate_without_wizard.test.sh
bash tests/unit/portability.test.sh
bash tests/unit/rewrite_file.test.sh
bash tests/unit/rest_file_end_marker.test.sh
bash tests/unit/keep_apply_values.test.sh
bash tests/unit/keep_stored_passwords.test.sh
bash tests/unit/harness_assert.test.sh
bash tests/unit/harness_run.test.sh
bash tests/unit/harness_host.test.sh
bash tests/unit/harness_fixture.test.sh
bash tests/unit/harness_deploy_log.test.sh
bash tests/unit/harness_single.test.sh
bash tests/unit/flex_schemas.test.sh
bash tests/unit/app_id_map_default.test.sh
bash tests/unit/gentest.test.sh
bash tests/unit/rest_client_contract.test.sh
bash tests/unit/rest_oauth_scripts.test.sh
bash tests/unit/rest_install_rerun.test.sh
bash tests/unit/env_file_check.test.sh
bash tests/unit/rest_url_wizard.test.sh
bash tests/unit/rest_client_hardening.test.sh
bash tests/unit/harness_rest.test.sh
bash tests/unit/harness_cdn.test.sh
bash tests/unit/harness_hosted.test.sh
bash tests/unit/rest_driver_prompts.test.sh
bash tests/unit/harness_ci.test.sh
bash tests/unit/release_template.test.sh
bash tests/unit/agent_skills.test.sh
bash tests/unit/release_docs.test.sh
bash tests/unit/patch_hooks.test.sh
bash tests/unit/connection_check_heredoc.test.sh
```

## Docker test harness

`tests/run.sh` runs **test cases** (see `GLOSSARY.md`) against the paired test
images below: each case generates its own dbFlow project and deploys the
fixture into its own schemas and workspace on one shared DB.

```bash
tests/run.sh single-sqlnet-sqlplus             # one test case
tests/run.sh multi-sqlnet-sql,flex-sqlnet-sql  # several, comma-separated
tests/run.sh --smoke                           # the smoke run: cases with SMOKE=YES
tests/run.sh --all                             # the full matrix: every case
tests/run.sh --list --smoke                    # only print the selection
tests/run.sh --host --smoke                    # the smoke run with dbFlow on this host (below)
```

It needs only Docker with compose (`docker compose` or `docker-compose`) and
bash, also macOS's bash 3.2: the steps run in the runner container. It pulls
the images from GHCR at the pinned `TEST_IMAGES_TAG`. To use images built
locally with `tests/images/build.sh`, set `IMAGE_PREFIX=dbflow-test-`.

**Apple Silicon**: the images are built for arm64 too, so nothing is emulated.
Give Docker (Docker Desktop, colima, ...) at least 6 GB of memory: the DB
alone takes about 2.5 GB. The DB needs about a minute to become healthy.

| File | Purpose |
|---|---|
| `compose.host.yml` | added by `run.sh --host`: publishes the ports of `db`, `ords` and `nginx` on `127.0.0.1`, each on a free port Docker picks |
| `compose.yml` | services `db`, `ords`, `runner` from the pinned image set, and `nginx` (profile `cdn`, image pinned by `NGINX_TAG` in `nginx/nginx.env`), which `run.sh` starts only when a token-only case is selected |
| `nginx/nginx.conf` | the cdn proxy: plain HTTP `proxy_pass` to ORDS with `underscores_in_headers off` and `ignore_invalid_headers on` (both nginx defaults, set explicitly), no TLS and no buffer or size tuning |
| `cases/<case>.env` | one file per test case, plain `KEY=value` lines: `PROJECT`, `PROJECT_MODE`, `CONN_MODE`, `SQLCLI` (REST: `REST_AUTH`, `oauth` for OAuth mode or `token` for token-only mode), `DB_APP_USER`, `WORKSPACE`, `APP_ID` (the id of the fixture's app, which the renderer writes into the export; unique on the DB and outside 3000-8999, which APEX reserves; `APP_ID_MAP` is not used), `SMOKE`, `RELEASE`. The schema folders follow from `PROJECT_MODE` (`lib/fixture.sh`) |
| `run.sh` | starts the containers, runs the selected cases one after the other, prints a summary |
| `lib/case.sh` | the steps of one case, run in the runner (with `--host`: on the host) |
| `lib/host.sh` | the host run's preflight (`host_missing_tools`) and its summary for the sign-off (`host_summary`) |
| `lib/common.sh` | `case_value`, `log` and `file_mode`, shared by `run.sh`, `lib/case.sh` and the unit tests |
| `lib/assert.sh` | the pass rule |
| `lib/fixture.sh` | the fixture renderer: maps the tokens of a fixture version to the case's mode layout and makes it the project's `db/`, `apex/`, `rest/` (the fixture convention is in its header); `fixture_gentest` adds the path coverage of `gentest.sh` (below) |
| `lib/rest.sh` | the REST cases' helpers: the installer of the case's mode, the ORDS base URL of its mode (`rest_base_url`), the values it prints for `apply.env`, the requests, the HTTP status, `api_level` and utPLSQL summary checks, and the underscore canary (`rest_canary`) |
| `lib/steps.sh` | steps 2-5, shared by `lib/case.sh` and the hosted run; the caller brings its own `run_checks` |
| `lib/deploy_log.sh` | checks on an apply log: the file that raised an error, the error of a failed schema clearing, and the facts of a `patch_log.expect` |
| `lib/single.sh` | the SINGLE x SQLNET cases' helper: whether `apply.sh` or `exec-sql.sh` stopped on a leftover proxy setup before any step |
| `ci/matrix.sh`, `ci/nightly.sh`, `ci/verdict.sh`, `ci/images.sh` | the logic of `.github/workflows/harness.yml` (CI below) |
| `manual/hosted-rest.sh`, `lib/hosted.sh` | the hosted run (below) and its helpers |
| `fixtures/v1`, `fixtures/v2` | the fixture versions (GLOSSARY.md: Fixture), each with its `checks.sql`; v2 also with the `patch_log.expect` of the patch v1 -> v2 |

**Path coverage (`gentest.sh`)**: before each fixture snapshot is committed,
the harness runs `.dbFlow/gentest.sh --init --hooks` into v1 and
`--patch --hooks` into v2 (`fixture_gentest`). `gentest.sh` (at the repo
root, also usable by hand in any project) writes a file into every folder
`define_folders` scans in that mode, in each schema folder of `db/` (FLEX
folders with their number prefix), into each folder's pre and post hook
folders, and into `rest/` (`access/roles`, `access/privileges`,
`access/mapping`, `modules`). Each file inserts its own path into the table
`DBFLOW_TEST` of its schema, which the global pre hook
`.hooks/pre/dbflow_test_<schema>.sql` creates. The global post hook
`.hooks/post/<mode>/dbflow_test_<schema>.sql` compares the files called with
the expected ones in order and raises ORA-20002 with the first difference, so a
folder that is not scanned, a file called twice or out of order fails the
deployment. It needs no utPLSQL and leaves the APEX apps alone; the files of
the other mode are removed. In `tables_ddl` the file is named
`<mode>_dbflow_test_ddl.sql`, so that it does not decide whether the
`tables` file is skipped in a patch. `tests/unit/gentest.test.sh` builds the
fixture with it for SINGLE, MULTI and FLEX and checks that `build.sh` calls
exactly the expected files.
Steps 4 and 5 (`apply.sh --init` on the v2 snapshot) are not path-checked:
v2 only holds the post hook of `--patch`.

Steps of every test case:

1. `setup.sh -g <project> -w` with `wiz_*` exported, then `setup.sh --install`
   (FLEX first adds the schemas of its data and app parts and, with `--add_workspace`, its `WORKSPACE`).
   SINGLE and MULTI get the workspace dbFlow names after the project, so
   their case files must expect it. The step checks `build.env`'s
   `WORKSPACE`, that `apply.env` has no `APP_ID_MAP` and that the install
   created the workspace. It REST-enables the app schema, as a project with
   REST modules does in `db/_setup`.
   **REST cases:** `setup.sh --install` is SQLNET only, so the schema and the
   workspace come from the project's own `db/_setup` with `CONN_MODE=SQLNET`
   and the connection given through the environment (ADR 0002). Then the
   installer of the case's mode (`install.sql` for OAuth mode,
   `install_no_oauth.sql` for token-only mode) runs non-interactively in the app
   schema from the project's `db/_setup/rest_compile/` copy, and the client
   token it prints (and in OAuth mode the OAuth client's `REST_OAUTH_BASIC_B64`)
   goes into `apply.env`, with `REST_ALLOW_HTTP=TRUE` for the plain http of
   `http://ords:8080/ords`. Steps 2-5 then deploy through REST. The OAuth case
   talks to ORDS directly, the token-only case through the cdn proxy
   (`http://nginx/ords`, `rest_ords_base` in `lib/case.sh`), which drops
   request headers with an underscore as a CDN such as Akamai does
2. fixture v1: `build.sh --init` and `apply.sh --init` on the empty schemas, without schema clearing
3. fixture v2: `build.sh --patch` and `apply.sh --patch`; the patch's apply log must show
   the facts of `fixtures/v2/patch_log.expect`: `tables/t_item.sql` skipped,
   `tables_ddl/t_item.1.sql` before `t_item.2.sql`, and no `t_tag.1.sql` (`lib/deploy_log.sh`)
4. `apply.sh --init` without `CLEAR_SCHEMA_ON_INIT` on the filled schemas **must fail** with ORA-00955,
   raised by `tables/t_item.sql` (ADR 0004)
5. `apply.sh --init` with `CLEAR_SCHEMA_ON_INIT=YES` must succeed
6. only with `RELEASE=YES` (single-sqlnet-sqlplus): `release.sh --source develop --target master`

The REST cases go on with the steps below. A step number means the same step in
every case, so they start after `release.sh`'s 6:

7. the negative checks: `GET compile` with a wrong client token, with the
   right one plus more characters and without one, and `POST compile` with a
   wrong one and without one, must each get HTTP 401; `impapp` with another
   `target-workspace` or `target-schema` must get HTTP 400 with the rejection
   of that target (`target_workspace ... is not allowed`, `target_schema ...
   is not allowed`), so a 400 for another reason fails. In OAuth mode every
   request carries a valid access token, so the 401 comes from rest_compile. A
   first `GET compile` with the right credentials must get 200. Any other
   status fails the step
8. the utPLSQL suite `rest_compile_test`, installed in the app schema for
   this step only (the installer never installs it) and dropped afterwards.
   Its output goes to `steps/8-utplsql.out`, not into the step log, as the
   suite's test names quote errors such as ORA-24344; the step passes when the
   suite's summary has tests and none failed or errored
9. an upgrade (GLOSSARY.md: Upgrade): the installer runs again over the
   installation. It must print no new client token, and in OAuth mode the same
   `REST_OAUTH_BASIC_B64`; with the credentials in `apply.env` (the old client
   token, in OAuth mode a new access token of the old OAuth client) `GET
   compile` must get 200 and report the `api_level` of the submodule's
   `rest_compile.pks`
10. schema clearing that fails (#68): the app schema gets `EXECUTE ON
    DBMS_AQADM` (from SYSTEM) and creates an AQ queue table `HARNESS_QT`,
    which is not part of the fixture. `apply.sh --init` with
    `CLEAR_SCHEMA_ON_INIT=YES` **must fail**, and the first error after
    `DROPPING ALL OBJECTS` in its output must be ORA-24005 from
    `lib/drop_all.sql`. Then the queue table is dropped (`dbms_aqadm`, also
    when the apply did not fail) and the grant revoked; the step fails if
    anything of the queue table is left. The clearing has dropped part of the
    schema by then; `rest_compile` stays. If clearing learns to handle queue
    tables (#74), the trigger becomes a flashback archive without FLASHBACK
    ARCHIVE ADMINISTER (ORA-20000)

The token-only case adds:

13. the underscore canary (#67): `POST compile` through the cdn proxy once
    with only the legacy header `file_name: harness_canary.sql` and once with
    only `file-name: harness_canary.sql`. Both must get HTTP 200 with
    `success:true`; the first must echo `file_name` null (the proxy dropped the
    header), the second the name. This proves steps 2-10 run behind a proxy
    that really drops underscore headers: with a plain pass-through that keeps
    them (`underscores_in_headers on`, or ORDS directly) the step fails. It
    runs right after step 1 (which installs rest_compile), before steps 2-10,
    and is never skipped, so a failing step 2-10 cannot hide it; when it
    fails, steps 2-10 are skipped

The SINGLE x SQLNET cases deploy as `<project>_depl`, while their schema
folder is `<project>`: steps 1-5 deploy into a **label folder** (ADR 0007).
They go on with the other two paths of ADR 0007:

11. a leftover proxy setup: a user `<PROJECT>` (from SYSTEM, `no
    authentication`) with `grant connect through <project>_depl`.
    `apply.sh --init` with `CLEAR_SCHEMA_ON_INIT=YES` and `exec-sql.sh
    <project> "create table HARNESS_PROXY_CANARY ..."` must each exit 2 with
    the preflight's message for that user, and their output must show no step
    (no file run, no schema clearing, no schema install). The objects of
    `DB_APP_USER` (count and newest DDL) must be unchanged and the canary
    table must not exist (it is dropped if it does). The user is dropped
    afterwards, also one an earlier run left behind
12. a schema password is ignored: with `DBFLOW_<project>_PWD=wrong`
    exported, `apply.sh --init` with `CLEAR_SCHEMA_ON_INIT=YES` must succeed
    and `checks.sql` of v2 pass, and `exec-sql.sh <project>` must connect as
    `<PROJECT>_DEPL`

`apply.sh` runs in a separate instance folder, as in a real setup. A step
passes when it exits 0 (step 4: non-zero with ORA-00955, step 10: non-zero
with ORA-24005 from schema clearing), when neither its
output nor a `*.log` written during the step matches
`ORA-[0-9]|PLS-[0-9]|SP2-[0-9]` (no allowlist, not even for ORA-24344; step 4
and step 10 are checked only against what they expect), and when the fixture version's
`checks.sql` passes after the deployment. `checks.sql` runs as the app schema,
connected the way dbFlow connects (ADR 0007: SINGLE as `DB_APP_USER`, MULTI and
FLEX with `DB_APP_USER` as proxy), so it needs no special privileges; it sees the
data and logic parts through the fixture's grants to the app schema. After a failed step the later steps
of the case do not run and are reported as `SKIP`, except the canary (step 13). A run whose
selected cases were all skipped exits 77, not 0, so it does not pass in CI; a
run with a skipped and a passed case (such as `--smoke`) exits 0.

**On failure** the case's folder goes to `tests/out/<case>/` (`HARNESS_OUT`):
the generated `project/` (with its depot), the `instance/` (with the dbFlow
apply logs in `_log/`), the output of every step in `steps/`, and
`compose.log` with `docker compose logs`. This holds however the case ends,
also on an `exit` or an unbound variable in a step; if `case.sh` ends before
it sets up the case's folder, the folder holds `case-exit.txt` and
`compose.log`. `run.sh` prints what the folder holds and exits 1.
When the stack does not start (an image that can't be pulled, a DB that does
not become healthy), each selected case gets a folder with `compose.log` and
`run.txt` saying so. A run stopped by SIGINT or SIGTERM (Ctrl-C, CI's step
timeout or a cancel) writes the same for the case it was running. The logs
are taken before the containers are removed.

Environment: `IMAGE_PREFIX`, `HARNESS_OUT`, `HARNESS_PROJECT` (compose
project name, default `dbflow-harness`), `HARNESS_KEEP=YES` (leave the
containers running; the next run reuses them, and a case whose schemas exist
already is installed with `setup.sh --install --force`; a REST case first ends the app schema's sessions, which ORDS keeps pooled), `DB_TIMEOUT`.
A run removes the containers only when it started the DB; it leaves a stack
that ran before it running, except for an nginx it started there itself for a
token-only case, which it removes again.

The passwords the harness uses (`DB_SYS_PWD` from `versions.env`, and the
`DB_APP_USER` password in `lib/case.sh`) are fixed test values, **not
secret**; see [Passwords](#passwords) and the [Licence notice](#licence-notice)
below, which covers the harness too.

## Host run: `tests/run.sh --host`

`tests/run.sh --host <case> | --smoke | --all` runs the same cases, steps and
pass rule as the normal run (exit codes, the log scan without an allowlist,
`checks.sql` after each deployment), but dbFlow runs **on the host**: its
bash, its tools, its SQL client. Only `db` and `ords` (and `nginx` for the
token-only case) run in Docker; `compose.host.yml` publishes their ports on
`127.0.0.1`, on ports Docker picks, so other stacks don't clash. The
token-only case reaches ORDS through nginx from the host, and its canary
(step 13) runs as in CI. There are no host- or macOS-specific case files:
the platform is not part of a test case. `--redolog` is not part of any step
(it needs bash >= 4, #57).

On macOS, `tests/run.sh --host --smoke` is the **smoke run** of the release
checklist (GLOSSARY.md: Smoke run, Sign-off; decided on #76). Set-up:

- `/bin/bash` (3.2) first on the `PATH`: `run.sh` runs `case.sh`, and through
  it dbFlow, with the `bash` the `PATH` finds
- BSD tools only: no Homebrew coreutils, grep, sed (or their `gnubin`) on the
  `PATH`
- `rsync`, `curl`, `jq`, `zip`, `git` (all in macOS's `/usr/bin`) and the
  Instant Client `sqlplus` (the harness's own SQL uses it too); `sql`
  (SQLcl) only for a SQLcl case
- Docker with compose, with the test images (`IMAGE_PREFIX=dbflow-test-`
  for images built locally)

For example, with Docker's binaries linked into a folder of their own so
that nothing else from Homebrew is on the `PATH`:

```bash
mkdir -p ~/dockerbin && ln -sf "$(command -v docker)" "$(command -v docker-compose)" ~/dockerbin/
env -i HOME="$HOME" TMPDIR="$TMPDIR" \
  PATH="/bin:/usr/bin:/usr/sbin:/sbin:/path/to/instantclient:$HOME/dockerbin" \
  /bin/bash tests/run.sh --host --smoke
```

Before any step (and before Docker is touched) a preflight checks that the
host has `rsync`, `curl`, `jq`, `zip`, `git`, `sqlplus` and the selected
cases' SQL client; if one is missing, the run exits 1 and names it
(`missing on this host: jq`). A `db` that runs already in the same compose
project without published ports (started by a run without `--host`) stops
the run with a message: remove it or set another `HARNESS_PROJECT`.

The cases' work folders go to `HARNESS_WORK` (default
`${TMPDIR:-/tmp}/dbflow-harness-host`), a failed case's folder to
`HARNESS_OUT/<case>` as usual. At the end the run prints, after the usual
summary, the summary to paste into the sign-off comment on the release PR,
also written to `HARNESS_OUT/host-summary.md`: PASS/FAIL/SKIP per step of
each case, the dbFlow commit (flagged when the checkout has uncommitted
changes), the OS (`sw_vers`, `uname -a`), `bash --version` (first line) and
the date. Any step that is not PASS makes it `Result: FAIL`.

## CI: `harness.yml`

`.github/workflows/harness.yml` runs the Docker harness on GitHub, one job per
test case:

| Trigger | Cases |
|---|---|
| push to `develop` | the **smoke run** (`SMOKE=YES`) |
| pull request into `master` | the **full matrix** (the release gate) |
| nightly, 03:00 UTC | the full matrix on `develop`, skipped when `develop` has not moved since the last green nightly |
| `workflow_dispatch` | input `cases`: `smoke` (default), `all` or `<case>,<case>,...`, the values of `run.sh` |

- A setup job picks the cases (`tests/ci/matrix.sh <event> [<cases>]`, which
  asks `run.sh --list`, so CI and a local run select the same cases) and
  builds the matrix from them; an unknown case or an empty selection fails it.
- Setup then waits until the pinned images are published
  (`tests/ci/images.sh wait`): a push to `develop` that bumps
  `TEST_IMAGES_TAG` starts `harness.yml` and `test-images.yml` at once, and
  the new tag only exists once `test-images.yml` has published it (ADR 0006).
  It asks the registry once a minute, at most 150 times; a tag still missing
  then fails setup with an error naming it.
- Each case job frees disk (dotnet, Android, GHC, ...), pulls the pinned
  images (`tests/ci/images.sh pull`: `TEST_IMAGES_TAG` of `versions.env`,
  `NGINX_TAG` of `nginx/nginx.env`) and runs `tests/run.sh <case>`, whose
  step times out after 30 minutes. A case whose steps were all skipped fails
  its job (exit 77). On failure, a timeout included, it uploads the case's
  failure folder (above) as the artifact `harness-failure-<case>`, kept for
  7 days. The timeout is on the step, not the job: a timed-out job counts as
  cancelled and would skip the upload.
- CI uses the upstream images (`ghcr.io/maikmichel/dbflow-test-*`,
  `DEFAULT_IMAGE_PREFIX` in `lib/common.sh`, as `run.sh`), also in a fork,
  which publishes no images of its own.
- The aggregate job **`harness`** depends on the setup and every case job and
  is red when setup failed or any case job failed, was cancelled or was
  skipped although the run was to test (`tests/ci/verdict.sh`). It runs
  always, also for a failed setup or a cancelled run, because a skipped
  required check would count as passing. It is the only
  check to be required on `master`; the branch protection is set up with the
  release mechanics.
- A newer push or PR commit cancels the run it replaces; a nightly or a run
  started by hand is never cancelled.
- **Nightly:** a scheduled run starts on the default branch, so it only runs
  once `harness.yml` is on `master`; it checks out `develop`. Its run on
  `master` does not tell which `develop` commit it tested, so a green nightly
  uploads a marker artifact `harness-nightly-<develop SHA>` (kept 90 days, an
  expired one still counts). The next nightly (`tests/ci/nightly.sh`) takes the
  newest marker of the last 10 green scheduled runs and skips when it names
  `develop`'s current commit; with no marker, or when GitHub can't be asked,
  it runs. A skipped nightly is green and carries the marker forward.
  Failures are reported through GitHub's usual e-mail.
- No secrets: the images are public, and the `GITHUB_TOKEN` needs only
  `contents: read`, and in the setup job `actions: read` (for the nightly's
  lookup).

The helpers in `tests/ci/` are plain bash (3.2 too) and unit-tested by
`tests/unit/harness_ci.test.sh` (with a stubbed `gh`).

## Hosted run

`tests/manual/hosted-rest.sh` (GLOSSARY.md: **Hosted run**) runs the REST
test steps against a token-only rest_compile installation that dbFlow does
not control, such as oracleapex.com, with nothing but the privileges of its
workspace schema. It is a manual release step, never part of the full matrix.

```bash
cp tests/manual/hosted.env.example tests/manual/oracleapex.env   # fill it in
tests/manual/hosted-rest.sh --i-own-this-workspace tests/manual/oracleapex.env
```

The case file (keys in `tests/manual/hosted.env.example`) names
`REST_SQL_URL`, the client token (or `REST_CLIENT_TOKEN` from the
environment), `WORKSPACE`, `SCHEMA` and an `APP_ID` that is free on that
instance; optional are `PROJECT`, `REST_ALLOW_HTTP` and `REST_PROXY`. It holds a
secret: `tests/manual/*.env` is ignored by git, and it never goes into
`tests/cases/`. The run reads it without sourcing it, so no shell code in it
runs: comments and `KEY=value` lines (`export`, quotes and a trailing
comment allowed, ADR 0008) with plain values, no `$` and no command
substitution; any other line stops the run with exit 2. **The run clears the schema**, so without
`--i-own-this-workspace` it exits 2 before any request.

In this order:

1. `scripts/setup/rest_compile/test_endpoints.sh`
2. the underscore canary (as in step 13 above). Both canary requests, the
   `checks.sql` requests of step 4 and the APEX version query send the
   browser headers `apply.sh` sends (`rest_curl` in `lib.sh`): Akamai resets
   a request with curl's user agent
3. a user-agent probe: the canary's `file-name` request (`POST compile`,
   `rest_canary_request`) with an honest `User-Agent: dbFlow/<version>` and
   with the browser headers `apply.sh` sends (`rest_curl` in `lib.sh`),
   reporting for each whether it passed the WAF (HTTP 200)
4. steps 1-5 of SINGLE x REST x token-only on fixture v1/v2. Step 1 only
   generates the project (rest_compile, the schema and the workspace exist);
   step 2 clears the schema first (`CLEAR_SCHEMA_ON_INIT=YES`), as it holds
   rest_compile and maybe an earlier run. After each deployment that must
   succeed, the fixture version's `checks.sql` runs through REST (`POST
   compile`, its `&1`-`&5` filled in and its `exit` left out,
   `hosted_checks_script`) and must answer `success:true`
5. a summary to paste into the release checklist: the commit SHA of the dbFlow
   checkout (marked when it has uncommitted changes), the instance host, the
   APEX version (asked with a block that raises it, so the request log shows
   one failed compile), the date and the dbFlow version, then PASS/FAIL per
   check. Only `test_endpoints.sh` and steps 1-5 with `checks.sql` decide
   the result; the canary and the user-agent probe are reported as
   informational, not judged (#76)

It needs nothing beyond the schema's own privileges, so it skips steps 7-13
of the Docker harness (the AQ step and the ADR 0007 checks need SYSTEM, the
utPLSQL suite and the upgrade need the DB side). It needs bash (3.2 too), git,
curl, jq and unzip. Its folder (`HOSTED_WORK`, default a new temporary
folder) keeps the project, the instance, the step logs, the answers and
`summary.md`. `HOSTED_WORK` must not exist yet or be empty, and must be
outside any git repository (exit 2 otherwise): the run never deletes a
folder. On exit the run removes the client token from the `apply.env` files
it wrote and names any file of its folder that still holds it. Every request
of the run's own (canary, probe, APEX version, `checks.sql`) honours the
case file's `REST_ALLOW_HTTP` (an `http://` URL is refused without it) and
`REST_PROXY`, as `apply.sh` does. The run exits 0 when every judged check
passed, 1 otherwise.

## Test images

The Docker test harness runs on a pre-built, paired set of images on GHCR
(see [ADR 0006](../docs/adr/0006-prebuilt-paired-test-images.md)):

| Image | Contents |
|---|---|
| `ghcr.io/maikmichel/dbflow-test-db` | Oracle Database 23ai Free (full image) with APEX, the ORDS schema and utPLSQL installed |
| `ghcr.io/maikmichel/dbflow-test-ords` | ORDS configured against the DB at `db:1521/FREEPDB1`, serving APEX on port 8080 |
| `ghcr.io/maikmichel/dbflow-test-runner` | Debian (glibc) with bash, git, curl, jq, zip, `sqlplus` (Instant Client) and SQLcl (`sql`) |

The three are only used as a set, under the one tag `TEST_IMAGES_TAG`.

- **`tests/versions.env`** pins every version, the shared tag and the test
  passwords. Nothing else hard-codes a version. The nginx of the harness's
  cdn proxy is no part of the images, so its tag (`NGINX_TAG`) is pinned in
  `tests/nginx/nginx.env`, which `run.sh` hands to `compose.yml`: any change
  of `versions.env` starts `test-images.yml`, which republishes the images.
- **`tests/images/build.sh [all|db|ords|runner]`** builds the images locally
  from `versions.env` (`DRY_RUN=1` prints the commands only); `--push` pushes
  them.
- **`tests/images/smoke.sh`** runs the three images together (DB as host `db`)
  and checks them: APEX, the ORDS schema and utPLSQL at their pinned versions,
  ORDS serving the APEX sign-in page at `/ords/apex`, `sqlplus` and `sql` in the runner
  connecting to `FREEPDB1`, `/licenses/` and the licence label. Without
  arguments it tests the images `build.sh` tags.
- **`.github/workflows/test-images.yml`** builds amd64 (on `ubuntu-24.04`) and
  arm64 (on the native `ubuntu-24.04-arm` runner), smoke-tests each arch and
  only then pushes it, and merges both
  into `TEST_IMAGES_TAG` and `latest`. It runs on `workflow_dispatch` and when
  `versions.env`, a Dockerfile or an image script changes on `develop`. A pull
  request into `develop` that touches those files builds and smoke-tests both
  archs but pushes nothing; re-run it from the PR's checks to test again.

To change a version, edit `tests/versions.env` and bump `TEST_IMAGES_TAG`. If an
image changes without a version changing, bump the `-rN` suffix of the tag. A
published tag is never overwritten: the workflow fails if `TEST_IMAGES_TAG`
already exists on GHCR, unless it is run by hand with the `force` input.

The ORDS image expects the DB at `db:1521/FREEPDB1`: the harness's
`compose.yml` reads `versions.env` and names its DB service `db`.

#### Package visibility

The harness and CI pull the images without logging in, so the three GHCR
packages must be public. The first run published `dbflow-test-db`,
`dbflow-test-ords` and `dbflow-test-runner` already public: they took the
visibility of this public repository. Check with an anonymous pull
(`docker logout ghcr.io`, then `docker pull`). If a package ever shows up
private, the workflow's `GITHUB_TOKEN` cannot change that: a repository owner
opens it under the owner's GitHub **Packages**, goes to **Package settings →
Danger Zone → Change visibility** and sets it to **Public**. Later pushes keep
the visibility.

### Passwords

The passwords baked into the images (`DB_SYS_PWD` for SYS/SYSTEM/PDBADMIN,
`ORDS_PUBLIC_USER_PWD`, `APEX_ADMIN_PWD` for the APEX `ADMIN` user of the
`INTERNAL` workspace) are fixed test values kept in `tests/versions.env`. They
are not secret: the images are public and only run as throwaway test
containers. Never use these images or passwords for anything else.

### Licence notice

The images contain Oracle Database Free, Oracle APEX, Oracle REST Data Services,
Oracle Instant Client and Oracle SQLcl. These are redistributed unmodified under
the [Oracle Free Use Terms and Conditions](https://www.oracle.com/downloads/licenses/oracle-free-license.html),
without any fee. Each image carries the licence text in `/licenses/` and points
to it with the OCI label `org.opencontainers.image.licenses`. The DB image also
contains utPLSQL, licensed under the Apache License 2.0 (`/licenses/utPLSQL/`).
