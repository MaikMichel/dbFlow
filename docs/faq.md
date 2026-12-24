# Frequently Asked Questions or Tips

## How can I correct an existing error retrospectively?

Sometimes it happens that an error slips in. This can happen, for example, if you forget to test the current version of the initial deployment (``init``). As soon as this happens and an error appears here, the subsequent deployments cannot build their predecessor cleanly.
If something like this happens, then you have to merge the error correction from *"top to bottom"*, i.e. from the production branch (**master** or **main**) down to the develop branch. This ensures that at the next deployment, the predecessor (e.g. version on **test**) can be built cleanly.

<center>
  ![Merging Deployment vs. Correction](images/merge_deployment_vs_correction.png){ width="400"}
</center>

## ProxyUser - connection problems

Sometimes it can happen that **dbFlow** or *SQLplus* or *SQLcl* cannot connect to the database. The error: ``ORA-01017: invalid username/password; logon denied`` is displayed. Please check the credentials and the notation in `apply.env`.

In `MULTI` and `FLEX` mode, **dbFlow** uses proxy authentication when the database folder schema differs from `DB_APP_USER` (`DB_APP_USER[schema_name]@database:port`). A `DBFLOW_<schema>_PWD` variable makes **dbFlow** connect directly as that schema instead. The schema is the folder name without a leading number prefix, so folder `db/1_hr` uses `DBFLOW_hr_PWD`. When every schema being deployed has its own `DBFLOW_<schema>_PWD`, `apply.sh` does not ask for `DB_APP_PWD` (and does not stop for it in CI mode).

In `SINGLE` mode, the folder under `db/` is only a label. **dbFlow** always connects directly as `DB_APP_USER`, without a proxy user, even when the folder has a different name (e.g. `db/app` with `DB_APP_USER=APP_DEV`). `DBFLOW_<schema>_PWD` is ignored in `SINGLE`; it is used only when `DB_APP_USER` is empty. dbFlux follows the same rule from version 6.0.0 on.

### SINGLE: "schema folder differs from DB_APP_USER, and DB_APP_USER may still connect through to it"

Up to 3.3.x, `SINGLE` used a proxy connection (`DB_APP_USER[folder]`) when the folder name differed from `DB_APP_USER`. Such a setup would now deploy into `DB_APP_USER`'s own schema. To catch it, `apply.sh` and `exec-sql.sh` (over SQLNET) check `user_proxies` before any step: when the folder name differs from `DB_APP_USER` (case-insensitive) and `DB_APP_USER` may still connect through to a user of that name (`alter user <folder> grant connect through <DB_APP_USER>`), they stop with exit code 2. Otherwise the folder is treated as a label and the run goes on, even when a user named like the folder exists, for example the schema of a second checkout of the same project with another `DB_APP_USER`. `CONN_MODE=REST` skips the check.

To fix it, either

- set `DB_APP_USER` in `apply.env` to the schema owner (the user named like the folder) and use its password, or
- switch the project to `PROJECT_MODE=MULTI` to keep proxy authentication, or
- revoke the proxy grant (`alter user <folder> revoke connect through <DB_APP_USER>`) if `DB_APP_USER` really is the schema to deploy into.

A `DBFLOW_<schema>_PWD` variable no longer helps in `SINGLE`.


