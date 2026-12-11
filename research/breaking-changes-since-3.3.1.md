# Breaking changes since 3.3.1

Research for [#38](https://github.com/MaikMichel/dbFlow/issues/38). The question: which behaviour changes affect an
existing 3.3.x user who updates the `.dbFlow` submodule **without touching
`build.env` / `apply.env`**?

## Sources and method

- `git log 3.3.1..origin/develop` (develop head `e69741c`) and `git diff 3.3.1..origin/develop`.
- Baseline = 3.3.1 **plus** master-only commits `e76029f` (#31, released as 3.3.2) and
  `8ea3253` (#34, flashback archive in `drop_all.sql`). Changes that already shipped in
  3.3.2 (`5fbc068`, `46dbeac`, `98ff3d0`, `27f7f94`, which are also on develop) are not listed as new.
- All claims are taken from the source files on `origin/develop` (`apply.sh`, `build.sh`,
  `lib.sh`, `setup.sh`, `genchlog.sh`, `lib/drop_all.sql`, `docs/`). Line numbers refer to
  `origin/develop`.
- Nothing was run against a database. The verdicts come from reading the code.

## Summary

| # | Change | Commit(s) | Breaking for existing config? |
|---|--------|-----------|-------------------------------|
| 1 | `apply.sh --init` no longer clears schemas unless `CLEAR_SCHEMA_ON_INIT=YES` | `f0ee1f4`, `9b21220`, `332ecf3` | **Yes**. The default flips. |
| 2 | SINGLE mode: no proxy connect when folder name != `DB_APP_USER` | `8bffd0a` | **Yes**, if SINGLE + `DB_APP_USER` differs from the schema folder |
| 3 | APEX import: parsing schema/workspace resolution, preflight, alias handling | `7a1b5d1`, `db6871c` | **Yes in edge cases**: SINGLE with `APP_SCHEMA != DB_APP_USER`, a misconfigured workspace, or `APP_OFFSET` aliases |
| 4 | New `APP_ID_MAP`, which overrides `APP_OFFSET` | `b3ad585`, `db6871c` | No, unless the wizard is re-run (see 5) |
| 5 | `setup.sh` wizard: new prompts and order, `apply.env` layout | `ea4e5e6`, `db6871c`, `332ecf3`, `673bb47` | **Yes for scripted/piped wizard input**. Interactive use is fine. |
| 6 | `genchlog.sh` rewritten as a standalone CLI | `635df2b`, `ff5a963` | **Yes for direct callers** (default output, format). Build-integrated use: cosmetic only. |
| 7 | `build.sh --onefile` | `e88aa5b` | No (opt-in) |
| 8 | `EXCLUDE_SCAN_DB_PATHES` (build) / `EXCLUDE_EXEC_DB_PATHES` (apply) | `aaab2ad`, `cb40ab2` | No (opt-in) |
| 9 | New scan paths `.hooks/pre/init`, `.hooks/pre/patch` | `e0dee10` | No, unless those folders already exist |
| 10 | Per-app shell hooks `apex/.../fNNN/.hooks/{pre,post}/*.sh` | develop (`apply.sh` `install_apps`) | No, unless such files already exist |
| 11 | REST connection mode (`CONN_MODE`, `REST_*`) | `2ad37b9` … `2510eaf` | No. The default is `CONN_MODE=SQLNET`. |
| 12 | `build.env` is now sourced before `lib.sh`; schema arrays computed in `lib.sh` | `5fbc068`+develop | No for dbFlow itself; low risk for custom scripts that source `lib.sh` |
| 13 | `apply.env` walk-up discovery | `f19a3d9`, `20c1ed5` | No. Only in `scripts/setup/rest_compile/test_endpoints.sh`. `lib.sh`/`apply.sh` still use `./apply.env`. |
| 14 | `DBFLOW_DEBUG`, `exec-sql.sh`, `setup.sh --agents` | `c1ae106`, `673bb47` | No (opt-in / new) |
| 15 | `lib/drop_all.sql` on develop is **missing** the #34 flashback fix | `74a3b8c` vs `8ea3253` | Release risk (regression if develop overwrites master) |

**Conclusion:** at least two silent semantic changes (1 and 2) and two CLI contract
changes (5 and 6) would hit users who change nothing. **A major version (4.0.0) is
justified.**

---

## Details

### 1. `--init` no longer drops schema objects by default

- **Commits:** `f0ee1f4` first added an opt-out `DO_NOT_CLEAR_SCHEMA_ON_INIT=YES`.
  `9b21220` replaced it with an opt-in `CLEAR_SCHEMA_ON_INIT=YES`. `332ecf3` made the wizard
  write it. `DO_NOT_CLEAR_SCHEMA_ON_INIT` never shipped in a release, so nobody needs a migration for it.
- **What changes:** `clear_db_schemas_on_init()` (`apply.sh` ~L1468) only runs `lib/drop_all.sql`
  when `CLEAR_SCHEMA_ON_INIT` is exactly `YES`. Otherwise it logs
  `Schemas will not be cleared because CLEAR_SCHEMA_ON_INIT is not set to YES`. In 3.3.1 every
  init always dropped all objects in all target schemas. The usage text and the init warning
  were reworded. `docs/deployment.md` documents the opt-in.
- **Breaking:** yes. It changes a default. An existing `apply.env` has no `CLEAR_SCHEMA_ON_INIT`, so
  an init run (typically CI with `DBFLOW_JENKINS`) against a non-empty schema now
  installs on top of existing objects. Expect `ORA-00955 name is already used` on
  tables/sequences, or leftover objects that used to be wiped. It fails safe (nothing is deleted),
  but deployments that used to work can now fail.
- **Upgrade note:** "`apply.sh --init` no longer clears the target schemas by default. If you
  rely on init to rebuild a schema from scratch (e.g. CI/test stages), add
  `CLEAR_SCHEMA_ON_INIT=YES` to that environment's `apply.env` (or export it). The value must be
  the uppercase `YES`."

### 2. SINGLE mode no longer uses a proxy connection

- **Commit:** `8bffd0a`.
- **What changes:** `get_connect_string()` (`lib.sh`) used to connect as
  `DB_APP_USER[schema]` whenever `DB_APP_USER != schema`, in every mode. 3.3.1 `docs/faq.md`
  documented this ("dbFlow will _ALWAYS_, if the directory != DB_APP_USER, perform the login as
  proxy user"). Now, with `PROJECT_MODE=SINGLE`, it always connects directly as
  `DB_APP_USER/DB_APP_PWD`. MULTI/FLEX keep the proxy behaviour. `DBFLOW_<SCHEMA>_PWD` overrides
  are unchanged.
- **Breaking:** yes, for SINGLE projects whose `db/<folder>` name differs from `DB_APP_USER`
  (a deployment/proxy user in a SINGLE project). Objects are now created in
  `DB_APP_USER`'s own schema instead of the folder schema, or the login fails if the proxy user
  has no direct privileges. Default wizard setups (`DB_APP_USER` = project = schema) are not
  affected.
- **Upgrade note:** "In SINGLE mode dbFlow now connects directly as `DB_APP_USER` and no longer
  uses proxy authentication. If your SINGLE project deployed via a proxy user, set `DB_APP_USER`
  to the schema owner, or provide `DBFLOW_<SCHEMA>_PWD` for a direct schema connection, or switch to MULTI."

### 3. APEX import target resolution, preflight and alias

- **Commits:** `7a1b5d1`, `db6871c` (`apply.sh` `resolve_apex_target`, `apex_target_validation_sql`,
  `validate_apex_import_targets`, `install_apps`). Documented in `docs/deployment.md` section
  "APEX targets over SQLNET".
- **What changes (SQLNET):**
  1. **Parsing schema in SINGLE** is now always `DB_APP_USER` (it was `APP_SCHEMA`).
  2. MULTI/FLEX: numeric order prefixes (`01_foo` → `foo`) are stripped from the parsing schema.
  3. New optional `APEX_WORKSPACE` in `apply.env` overrides `WORKSPACE` or the FLEX directory.
  4. **New preflight** before any deployment step: for each app in the artifact, it checks that the
     workspace exists and that the parsing schema is assigned to it (`apex_workspace_schemas`).
     On failure it stops with exit 2, keeps the artifacts, does not write `version.md`, and does not archive the run as a failure.
     In 3.3.1 a missing workspace only printed `Workspace: X not found!` and the run went on.
  5. The import block now runs `whenever sqlerror exit failure` before `@@install.sql`.
  6. **Alias:** when an offset/ID change applies, 3.3.1 always forced the alias to
     `<appid>_<APP_OFFSET>`. Now the exported alias is kept unless another app already uses it.
     Only then is `<appid>_<offset>` used.
- **Breaking:** in edge cases:
  - SINGLE with `APP_SCHEMA != DB_APP_USER`: apps are now parsed as `DB_APP_USER`.
  - Environments whose workspace/schema assignment was wrong (or not visible to the connecting
    user) now fail hard in the preflight instead of only warning.
  - `APP_OFFSET` users: the deployed app's alias can change from `100_1000` to the
    original alias. That breaks links/bookmarks to the old alias, or post-hooks that expect it.
- **Upgrade note:** "APEX imports now validate workspace and parsing-schema assignment before
  deploying and stop with exit 2 if the check fails. In SINGLE mode the parsing schema is
  `DB_APP_USER`. Use `APEX_WORKSPACE` in `apply.env` to override the workspace. With
  `APP_OFFSET`, the exported alias is kept when it is free. Review hooks or links that relied on
  `<id>_<offset>` aliases."

### 4. `APP_ID_MAP`

- **Commits:** `b3ad585` (REST), `db6871c` (SQLNET and wizard).
- **What changes:** new `APP_ID_MAP="src:target,..."` in `apply.env`. When it is set,
  `get_app_id_offset` returns 0 (so `APP_OFFSET` is ignored), and every app in the artifact
  **must** be in the map. Otherwise `No APP ID mapping found ...` stops the run (exit 3, or exit 2 in the preflight).
  `print_info` now logs the map.
- **Breaking:** not by itself (unset means the old behaviour). See item 5 for how the wizard can set it.
- **Upgrade note:** "`APP_ID_MAP` overrides `APP_OFFSET`. Once set, every deployed app must
  have an entry. Add new apps to the map before deploying them."

### 5. `setup.sh` wizard

- **Commits:** `ea4e5e6` (REST mode), `db6871c` (APP_ID_MAP), `332ecf3` (CLEAR_SCHEMA_ON_INIT),
  `673bb47` (`--agents`).
- **What changes:**
  - The **first question** is now `Which connection mode should be used? SQLNET or REST`. REST
    forces SINGLE and asks REST_* questions instead of TNS/admin/app-user.
  - New questions: app id mapping (defaults to an identity map built from `apex/f*` dirs, e.g.
    `1111:1111`), and `Clear target schema on init deployment?` (default `NO`).
  - The generated `apply.env` gains `CONN_MODE`, `APP_ID_MAP` (or an example comment),
    `CLEAR_SCHEMA_ON_INIT`, and REST_* in REST mode. The DB_* blocks are written only for SQLNET.
  - `--install` refuses to run with `CONN_MODE=REST`. New `--agents` flag.
- **Breaking:**
  - Anyone driving `setup.sh --wizard` / `--apply` with piped or heredoc answers: the answer
    order shifts (new first prompt, extra prompts), so answers end up in the wrong fields.
  - Re-running the wizard on an existing SINGLE/MULTI project that uses `APP_OFFSET`: accepting the
    pre-filled identity `APP_ID_MAP` silently disables `APP_OFFSET`. Apps then deploy to their
    source IDs, which overwrites the wrong app in shared instances.
  - Re-running and accepting the default `NO` for clearing combines with item 1.
- **Upgrade note:** "The wizard asks for the connection mode first and adds questions for
  `APP_ID_MAP` and `CLEAR_SCHEMA_ON_INIT`. Update any scripted wizard input. If you use
  `APP_OFFSET`, clear the suggested `APP_ID_MAP` when re-running the wizard."

### 6. `genchlog.sh`

- **Commits:** `635df2b` (rewrite, `build.sh` now calls it), `ff5a963` (macOS fixes).
- **What changes:**
  - Standalone: without `--file` it now **prints to stdout**. In 3.3.1 it wrote `changelog.md`.
    `PROJECT` is no longer required. New `--label` and `--append-existing`.
  - Output format: `# Changelog` / `## <label> (<date>)` / `### <Intent>` / `* line`, with ticket
    links `[View](TICKET_URL<id>)`. 3.3.1 standalone wrote `## <Intent>` / `- line`, with a
    different ticket-link format, and only when `INTENT_PREFIXES` was set.
  - Build-integrated changelog (`build.sh` `write_changelog`): the inline `gen_changelog`
    function was removed and `genchlog.sh --append-existing` is called instead. The heading changes from
    `# <PROJECT> - Changelog` / `## <tag>` to `# Changelog` / `## <version>`. For patch builds with
    `--start`, the start commit is used as the range start (it was the previous tag for
    labels, while the commit range was already start...end).
- **Breaking:** for scripts/CI that call `genchlog.sh` directly and expect `changelog.md` or the
  old layout. For build users it is only a cosmetic difference in `changelog_*.md`, unless a report
  template parses the old heading.
- **Upgrade note:** "`genchlog.sh` prints to stdout unless `--file` is given, and uses a new
  Markdown layout. Pass `--file changelog.md` to keep writing a file. Build-generated changelogs now use
  the build version as heading and no longer include the project name."

### 7. `build.sh --onefile` (`-o`)

- **Commit:** `e88aa5b`.
- Opt-in. It inlines all DB/hook/REST/APEX scripts into top-level `<mode>_<schema>_<version>.sql`,
  `<mode>_apex_<version>.sql` and `<mode>_rest_<version>.sql`, deletes `apex db reports rest .hooks
  .gitignore build.env` from the artifact, and refuses `--apply`. Such artifacts can **not** be
  installed with `apply.sh`. **Not breaking.** Upgrade note: "New `--onefile` produces
  self-contained scripts for manual execution and is not compatible with `apply.sh`."

### 8. Include/exclude paths

- **Commits:** `aaab2ad` (`EXCLUDE_SCAN_DB_PATHES`, exact-match filter of `SCAN_PATHES` in
  `lib.sh` `define_folders`, logged by build), `cb40ab2` (`EXCLUDE_EXEC_DB_PATHES`: apply comments
  out matching `@@` lines in the install files via `prepare_excludes`).
- Both are optional bash arrays and do nothing when unset. **Not breaking.**

### 9. Mode-specific pre-hook folders

- **Commit:** `e0dee10`. `SCAN_PATHES` now contains `.hooks/pre/init` (init) and `.hooks/pre/patch`
  (patch) right after `.hooks/pre`.
- Only breaking if a project already has files in `db/<schema>/.hooks/pre/init|patch/`: they were
  ignored before and now run. Upgrade note: "Files in `db/<schema>/.hooks/pre/init` and
  `.../pre/patch` now run in the respective mode."

### 10. Per-application shell hooks

- `install_apps` now runs every `.hooks/pre/*.sh` and `.hooks/post/*.sh` inside each APEX app
  directory (`apex/.../fNNN/`), before and after its import. Only relevant if such files already exist.
  They must be executable.

### 11. REST connection mode

- **Commits:** `2ad37b9`, `f19da74`, `9531e67`, `06930ae`, `b3ad585`, `ed4dc02`, `89e93fc`,
  `25512c5`, `fb783d2`, `662141f`, `2510eaf`, `28cd70f`, plus `rest_compile` sources.
- New vars: `CONN_MODE` (default `SQLNET`), `REST_SQL_URL`, `REST_APP_SCHEMA`, `REST_WORKSPACE`,
  `REST_OAUTH_TOKEN_URL`, `REST_OAUTH_BASIC_B64`, `REST_USES_OAUTH` (default `TRUE`), `REST_PROXY`,
  `REST_CLIENT_TOKEN`. They are required only when `CONN_MODE=REST`. `check_vars` validates them,
  and `DB_APP_USER`/`DB_TNS` are required only for SQLNET. REST requires `jq` (OAuth) and SINGLE.
- `CONN_MODE` must be `SQLNET` or `REST` (case-sensitive in `apply.sh`). Any other value now aborts.
  **Not breaking** for existing configs (unset means SQLNET). No variable was renamed or removed.

### 12. Sourcing order and schema arrays

- `apply.sh`/`build.sh` now source `build.env` **before** `.dbFlow/lib.sh`. `lib.sh` computes
  `DBFOLDERS`/`DBSCHEMAS`/`SCHEMAS` in `define_folders_and_schemas()` when it is sourced and again after
  extraction (#30 fix, partly in 3.3.2). This is internal. Custom user scripts that source
  `lib.sh` *before* `build.env` and use `SCHEMAS` will see an incomplete list (`SCHEMAS` used to be
  computed in `apply.sh`). Low risk.
- Cosmetic: colour codes `\e` → `\033`, `echo_info`, `grayed` timelog level, and the admin
  connection message now goes through `timelog`.

### 13. `apply.env` walk-up discovery

- **Commits:** `20c1ed5`, `f19a3d9`. The walk-up from the CWD (like git's `.git` lookup) exists only in
  `scripts/setup/rest_compile/test_endpoints.sh`, and only when `REST_SQL_URL` is unset.
  `lib.sh`, `apply.sh`, `build.sh` and `exec-sql.sh` still read `./apply.env` and `./build.env`
  from the CWD. **Not breaking.** The ticket's premise that `lib.sh` does this is not borne out by the code.

### 14. Other new opt-ins

- `DBFLOW_DEBUG=1|TRUE|true|YES|yes` copies generated SQL blocks to `<LOG_PATH>/debug_<version>`
  (`c1ae106`).
- `exec-sql.sh` (SQLNET only) and `setup.sh --agents` (writes a managed block into `AGENTS.md`)
  (`673bb47`).
- The changelog SQL file `changelog_*.md.sql` is no longer deleted after execution (the `rm` is
  commented out), and changelog/release-note files are now included with `@@` instead of `@`. These are minor.
- `release.sh`: `${build^^}` was replaced with `tr` for bash 3 / macOS (`46ff5c9`). Same behaviour.

### 15. Release risk: `drop_all.sql` divergence

- master `8ea3253` (#34) made `drop_all.sql` skip `SYS_FBA_%` objects, run
  `ALTER TABLE ... NO FLASHBACK ARCHIVE` on ORA-55610 and retry, and ignore ORA-00942. develop
  (`74a3b8c`) only adds `define MODE` and a trailing prompt. `git diff origin/master origin/develop
  -- lib/drop_all.sql` shows develop would **revert** #34. When merging develop into master for 4.0.0,
  keep both changes. Otherwise `CLEAR_SCHEMA_ON_INIT=YES` users with flashback-archived tables regress.
- Also: `CHANGELOG.md` on develop has no entries for any of the above yet. Its top entry is 3.3.2.
  Note that `apply.sh` compares the dbFlow version written into the artifact with `.dbFlow/CHANGELOG.md` and
  prompts on mismatch (unless `DBFLOW_JENKINS`). Build and apply environments should
  therefore be updated together.

## Is 4.0.0 justified?

Yes. Under semver, items 1 (default flips from destructive to non-destructive), 2 (SINGLE
connection semantics), 5 (wizard input contract) and 6 (`genchlog.sh` default output) each
change behaviour for users who change no config. Item 3 adds a hard-failing preflight. A minor
release would understate these. The release notes should open with an "Upgrading from 3.x" section
built from the upgrade notes above, led by `CLEAR_SCHEMA_ON_INIT` and the SINGLE-mode proxy change.
