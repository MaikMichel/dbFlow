# Environment variables override apply.env

Every variable that exists in the environment when a dbFlow script starts wins over the variable of the same name in `apply.env`, even when its value is empty. The environment is expected to be configured correctly. The rule covers `apply.env` only; `build.env` is versioned project configuration and is not affected. In CI/CD there is no `apply.env` (it is git-ignored) and all values are injected by the pipeline, so the rule matters mostly locally. That is why each run prints the names (never the values) of the variables it took from the environment. Values that came from the environment, passwords in particular, are never written back to `apply.env`.

## Considered Options

- **File wins over the environment** (the old behaviour, and what sourcing `apply.env` does by default): rejected, because a blank `DB_APP_PWD=` line in the file wiped a password exported by a pipeline.
- **Only non-empty environment values win**: rejected, for the simpler rule that the environment is the source of truth whenever a variable exists there.
- **Only secrets follow the rule**: rejected. One rule for every variable is easier to explain, and it extends the `REST_CLIENT_TOKEN` precedence from ADR 0001.

## Consequences

- A variable still exported in a developer's shell (e.g. `DB_TNS` from another project) silently changes the target, which is why the override is always printed.
- The environment has to be recorded at script start, before `build.env` is sourced, so that a value from `build.env` is not mistaken for an environment value.

## Amendment: generating apply.env writes environment values, except secrets (#110)

Generating `apply.env` with `setup.sh` is not a run: there a value from the environment is the default for its variable and is written to the new file (#110). Secrets are the exception: a password or the client token from the environment is never written; the value from the previous `apply.env` is kept, or one given through a `wiz_*` variable is written (#110 review, #112).
