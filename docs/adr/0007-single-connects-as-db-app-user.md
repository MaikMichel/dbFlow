# In SINGLE mode dbFlow and dbFlux always connect as DB_APP_USER

Up to 3.3.x, dbFlow used a proxy connection (`DB_APP_USER[folder]`) in SINGLE mode whenever the schema folder under `db/` had a different name from `DB_APP_USER`. As a result, a folder name like `db/app` could not be used with an environment-specific user like `APP_DEV`. Now both dbFlow and dbFlux treat the SINGLE schema folder as a label only. They always connect as `DB_APP_USER` and ignore `DBFLOW_<SCHEMA>_PWD` / `dbFlux_<SCHEMA>_PWD`. A schema password is used only when `DB_APP_USER` is empty. MULTI and FLEX keep proxy authentication.

There is no `CURRENT_SCHEMA`, so a 3.3.x proxy setup (a separate deploy user with a proxy grant) would now deploy quietly into the deploy user's own schema. To catch that, `apply.sh` and `exec-sql.sh` run a preflight over SQLNET. In SINGLE, when the folder name differs from `DB_APP_USER` (case-insensitive) and a user of that name exists in `all_users`, they stop with exit 2 before any step. dbFlux only warns before compiling. REST mode skips the check.

## Considered Options

- **Restore the 3.3.x proxy behaviour**: rejected. In SINGLE mode there is only one schema, so the folder name cannot also select the schema without blocking environment-specific users.
- **Let a schema password win in SINGLE (dbFlow's first version)**: rejected. dbFlux had already shipped the opposite rule, and two tools that connect differently to the same project make "compiles in the editor, fails on deploy" bugs.
- **Preflight by name comparison only**: rejected, because it blocks exactly the label case this change exists for.
- **Preflight behind a config flag (e.g. `SINGLE_FOLDER_IS_LABEL=YES`)**: rejected. It is a new variable every SINGLE project with a label folder would need, and the `all_users` lookup tells the two cases apart without one.

## Consequences

- If the deploy user is not allowed to see the old schema in `all_users`, the preflight cannot catch the leftover proxy setup. The upgrade notes say so.
- The SINGLE × SQLNET test cases check all three paths: a label folder deploys, a leftover proxy setup stops with exit 2, and a schema password is ignored.
