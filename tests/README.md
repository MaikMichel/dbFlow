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
```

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
  passwords. Nothing else hard-codes a version.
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
`compose.yml` (#70) will read `versions.env` and must name its DB service `db`.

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
