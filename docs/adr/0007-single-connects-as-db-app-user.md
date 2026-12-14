# In SINGLE mode dbFlow and dbFlux always connect as DB_APP_USER

Up to 3.3.x, dbFlow used a proxy connection (`DB_APP_USER[folder]`) in SINGLE mode whenever the schema folder under `db/` had a different name from `DB_APP_USER`. As a result, a folder name like `db/app` could not be used with an environment-specific user like `APP_DEV`. Now both dbFlow and dbFlux treat the SINGLE schema folder as a label only. They always connect as `DB_APP_USER` and ignore `DBFLOW_<SCHEMA>_PWD` / `dbFlux_<SCHEMA>_PWD`. A schema password is used only when `DB_APP_USER` is empty. MULTI and FLEX keep proxy authentication.

There is no `CURRENT_SCHEMA`, so a 3.3.x proxy setup (a separate deploy user with a proxy grant) would now deploy quietly into the deploy user's own schema. To catch that, `apply.sh` and `exec-sql.sh` run a preflight over SQLNET. In SINGLE, when the folder name differs from `DB_APP_USER` (case-insensitive) and `DB_APP_USER` may still connect through to a user of that name (a row in `user_proxies` with that `CLIENT`), they stop with exit 2 before any step. dbFlux only warns before compiling. REST mode skips the check.

## Considered Options

- **Restore the 3.3.x proxy behaviour**: rejected. In SINGLE mode there is only one schema, so the folder name cannot also select the schema without blocking environment-specific users.
- **Let a schema password win in SINGLE (dbFlow's first version)**: rejected. dbFlux had already shipped the opposite rule, and two tools that connect differently to the same project make "compiles in the editor, fails on deploy" bugs.
- **Preflight by name comparison only**: rejected, because it blocks exactly the label case this change exists for.
- **Preflight on `all_users` (a user named like the folder exists)**: rejected. It cannot tell a leftover proxy target from an unrelated user of that name, so it blocks two checkouts of one project on the same database with different `DB_APP_USER`s when the folder is named after one of them. The proxy grant is what makes a 3.3.x setup, and `user_proxies` shows it to `DB_APP_USER` without extra privileges. `PROXY_USERS` needs DBA rights.
- **Preflight behind a config flag (e.g. `SINGLE_FOLDER_IS_LABEL=YES`)**: rejected. It is a new variable every SINGLE project with a label folder would need, and the `user_proxies` lookup tells the two cases apart without one.

## Consequences

- A user named like the folder does not stop the run unless `DB_APP_USER` holds a proxy grant to it.
- A 3.3.x setup whose proxy grant was already revoked is not caught; without the grant it could not have deployed in 3.3.x either.
- The SINGLE × SQLNET test cases check all three paths: a label folder deploys, a leftover proxy setup (a user named like the folder with `grant connect through DB_APP_USER`) stops with exit 2, and a schema password is ignored.
