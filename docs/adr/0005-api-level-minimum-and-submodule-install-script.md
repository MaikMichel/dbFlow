# api_level is a rising minimum, and the install script comes from the project's submodule

A rest_compile installation reports one `api_level` in its health check (`GET compile`). The number only goes up. Each client (dbFlow's `apply.sh` and dbFlux) states the minimum it needs and accepts any higher level. A breaking change raises that minimum, so there is no maximum and no exact match. For 4.0.0 the minimum is 4, and it covers every REST call, plain file compile included. Clients check it once before their first request: `apply.sh` stops a REST deployment with an upgrade hint, in CI mode too. The health check needs the same credentials as every other endpoint. A client reads 401/403 as bad credentials and a 200 with a lower level as a server to upgrade. The package version `c_version` follows the dbFlow release and is only informational.

dbFlux takes the install script from the project's own `.dbFlow/scripts/setup/rest_compile/`, because that copy matches the `apply.sh` that will talk to the server. If that script's level is below dbFlux's minimum, dbFlux asks for a submodule update instead of offering a newer script. Only when the project has no `.dbFlow` copy does dbFlux fall back to the release tag `refs/tags/<dbFlow release>` (bare, e.g. `4.0.0`) of the oldest release that provides its minimum. It never downloads from a branch.

Users install the script by hand through SQL Workshop, whose upload dialog doesn't show the hidden `.dbFlow/` folder. So `setup.sh` still copies the script for the project's mode (`install.sql` or `install_no_oauth.sql`) and the readme to `db/_setup/rest_compile/`. A `setup.sh` refresh command rewrites that copy, and also picks up a later change of mode. In REST mode, `apply.sh` warns, with that command, when the copy's `c_version` differs from the submodule's. It never rewrites the copy itself. dbFlux's guide points at the copy, and shows the refresh command when the copy is out of date. Without `.dbFlow`, dbFlux saves the script from the release tag wherever the user picks.

## Considered Options

- **Exact `api_level` match**: rejected, because every server upgrade would break clients that work with the newer level.
- **Per-feature minimum levels (the old `assertRestApiLevel` checks)**: rejected for 4.0.0. Without backward compatibility, a level 3 server can't safely take any request, compile included.
- **A health check that needs no credentials**: rejected, because it would tell anyone the installed version.
- **Download from `develop` (as before) or `master`**: rejected, because a moving branch gives a script that matches neither the project's `apply.sh` nor dbFlux.
- **No copy in `db/_setup`, only producing the file on demand**: rejected, because users without dbFlux need a visible file to upload before REST mode works at all.
- **`apply.sh`/`build.sh` refresh the copy automatically**: rejected, because a deployment script would change versioned project files as a side effect, in CI runs too.
- **Always use dbFlux's pinned tag**: rejected, because a project on an older or newer dbFlow would get a server its own `apply.sh` doesn't match.

## Consequences

- Upgrading rest_compile means updating the dbFlow submodule first, and then re-running the install script.
- The full contract (meaning of the level, current minimum, the credentials each mode needs, header names, removed parameters, error handling) is written down in rest_compile's `readme.md` under "Client contract". dbFlux implements against that section.
