# Questions and tips { #frequently-asked-questions-or-tips }

## How do I correct an error that is already released? { #how-can-i-correct-an-existing-error-retrospectively }

For example, the init deployment of the current version no longer works, because nobody tested it. Then the next release tests fail too, because they start with that init.

Correct the error on the production branch (`master` or `main`) and merge it **down** through the stages to `develop`. From then on, every branch can build its previous version again.

![A deployment is merged up to production, a correction is merged down from it](images/merge_deployment_vs_correction.png){ width="400" }

## dbFlow cannot connect: ORA-01017 { #proxyuser-connection-problems }

`ORA-01017: invalid username/password; logon denied` means that the user or the password in `apply.env` is wrong. Which user dbFlow connects as depends on the project mode:

| Project mode | Connection |
|---|---|
| `SINGLE` | always directly as `DB_APP_USER`. The folder below `db/` is only a label, so `db/app` with `DB_APP_USER=APP_DEV` is fine |
| `MULTI`, `FLEX` | through the proxy user, `DB_APP_USER[schema_name]`, if the schema is not `DB_APP_USER` itself |
| `MULTI`, `FLEX` with `DBFLOW_<schema>_PWD` | directly as that schema, with this password |

- `<schema>` is the name of the folder without a leading number: `db/1_hr` uses `DBFLOW_hr_PWD`.
- If every schema of the deployment has such a variable, `DB_APP_PWD` is not needed.
- In `SINGLE`, `DBFLOW_<schema>_PWD` is ignored, except when `DB_APP_USER` is empty.
- dbFlux follows the same rule from version 6.0.0 on.

### SINGLE: "schema folder differs from DB_APP_USER, and DB_APP_USER may still connect through to it"

**Why you see this:** up to 3.3.x, `SINGLE` used a proxy connection if the folder had another name than `DB_APP_USER`. Since 4.0.0, dbFlow connects directly as `DB_APP_USER`. Your project looks like one that still relies on the proxy, and it would now be deployed into the wrong schema. So `apply.sh` and `exec-sql.sh` stop with exit code 2 before they change anything.

**What to do**, one of these:

- `DB_APP_USER` was only the deploy user: set it in `apply.env` to the owner of the schema, and use that password.
- You want to keep the proxy user: switch the project to `PROJECT_MODE=MULTI`.
- `DB_APP_USER` really is the schema to deploy to: take the proxy right away with `alter user <folder> revoke connect through <DB_APP_USER>`.

**When exactly it stops:** if the name of the folder is not `DB_APP_USER` (upper and lower case do not matter), and `DB_APP_USER` may connect through to a user with the name of the folder. A user with that name alone is no problem. In REST mode there is no such check.
