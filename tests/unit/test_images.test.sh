#!/usr/bin/env bash
# Structural tests for the paired test images (issue #69,
# docs/adr/0006-prebuilt-paired-test-images.md).
# No Docker or GitHub needed: they read tests/versions.env, the three
# Dockerfiles, tests/images/build.sh and .github/workflows/test-images.yml.
#
#   bash tests/unit/test_images.test.sh

DBFLOW_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
VERSIONS="${DBFLOW_DIR}/tests/versions.env"
IMAGES_DIR="${DBFLOW_DIR}/tests/images"
WORKFLOW="${DBFLOW_DIR}/.github/workflows/test-images.yml"
BUILD_SCRIPT="${IMAGES_DIR}/build.sh"
README="${DBFLOW_DIR}/tests/README.md"

failures=0
passes=0

pass() { passes=$((passes + 1)); echo "ok   - $1"; }
fail() { failures=$((failures + 1)); echo "FAIL - $1"; if [[ -n "${2:-}" ]]; then echo "       $2"; fi; }

assert_true() {
  local name=$1; shift
  if "$@"; then pass "${name}"; else fail "${name}"; fi
}

file_has() { [[ -f "$1" ]] && grep -Eq -- "$2" "$1"; }
file_lacks() { [[ -f "$1" ]] && ! grep -Eq -- "$2" "$1"; }

# build.sh is the one parser of versions.env and the Dockerfile ARGs: sourcing
# it gives pinned (value of a key), dockerfile_args (non-builtin ARGs of a
# Dockerfile) and IMAGES, without building anything.
# DRY_RUN guards against a build.sh that builds when sourced.
export DRY_RUN=1
# shellcheck source=SCRIPTDIR/../images/build.sh
if ! source "${BUILD_SCRIPT}" >/dev/null 2>&1 || ! declare -F pinned dockerfile_args >/dev/null; then
  echo "FAIL - tests/images/build.sh can be sourced for pinned and dockerfile_args"
  exit 1
fi
set +o errexit +o nounset +o pipefail

#########################################
# tests/images/build.sh helpers
#########################################

assert_true "build.sh --images lists db, ords and runner" \
  test "$("${BUILD_SCRIPT}" --images | tr '\n' ' ' | xargs -n1 | sort | xargs)" == "db ords runner"
assert_true "build.sh --tag prints TEST_IMAGES_TAG" \
  test "$("${BUILD_SCRIPT}" --tag)" == "$(sed -n 's/^TEST_IMAGES_TAG=//p' "${VERSIONS}")"
assert_true "dockerfile_args skips the builtin platform ARGs" \
  bash -c "! grep -qw TARGETARCH <<< \"$(dockerfile_args "${IMAGES_DIR}/db/Dockerfile")\""

#########################################
# tests/versions.env
#########################################

REQUIRED_KEYS="DB_VERSION APEX_VERSION ORDS_VERSION UTPLSQL_VERSION
INSTANTCLIENT_VERSION INSTANTCLIENT_DIR SQLCL_VERSION DEBIAN_TAG TEMURIN_TAG
TEST_IMAGES_TAG DB_SYS_PWD ORDS_PUBLIC_USER_PWD APEX_ADMIN_PWD"

assert_true "tests/versions.env exists" test -f "${VERSIONS}"

for key in ${REQUIRED_KEYS}; do
  value="$(pinned "${key}" 2>/dev/null)"
  if [[ -n "${value}" ]]; then pass "versions.env pins ${key}"; else fail "versions.env pins ${key}" "missing or empty"; fi
  if [[ "${value}" == *latest* ]]; then fail "${key} is not a floating 'latest'" "${value}"; fi
done

assert_true "versions.env sources cleanly in bash" \
  bash -c "set -o errexit -o nounset; source '${VERSIONS}'; [[ -n \"\${DB_VERSION}\" ]]"

assert_true "versions.env pins APEX 26.2" test "$(pinned APEX_VERSION)" == "26.2"
assert_true "versions.env pins an ORDS 26.x release" file_has "${VERSIONS}" '^ORDS_VERSION=26\.[0-9]+\.[0-9]+$'
assert_true "versions.env pins an exact 23ai Free release (four-part, no -lite)" \
  file_has "${VERSIONS}" '^DB_VERSION=23\.[0-9]+\.[0-9]+\.[0-9]+$'

tag="$(pinned TEST_IMAGES_TAG)"
for key in DB_VERSION APEX_VERSION ORDS_VERSION; do
  value="$(pinned "${key}" 2>/dev/null)"
  if [[ -n "${value}" && "${tag}" == *"${value}"* ]]; then
    pass "TEST_IMAGES_TAG names ${key}"
  else
    fail "TEST_IMAGES_TAG names ${key}" "tag '${tag}', ${key} '${value}'"
  fi
done
utplsql="$(pinned UTPLSQL_VERSION)"
if [[ -n "${utplsql}" && "${tag}" == *"${utplsql#v}"* ]]; then pass "TEST_IMAGES_TAG names UTPLSQL_VERSION"; else fail "TEST_IMAGES_TAG names UTPLSQL_VERSION" "tag '${tag}'"; fi

debian_tag="$(pinned DEBIAN_TAG)"
if [[ -n "${debian_tag}" && "${debian_tag}" != *alpine* ]]; then pass "Debian base tag is glibc (not Alpine)"; else fail "Debian base tag is glibc (not Alpine)" "${debian_tag}"; fi
assert_true "the old RUNNER_BASE_TAG name is gone" \
  bash -c "! grep -rq RUNNER_BASE_TAG '${VERSIONS}' '${IMAGES_DIR}' '${WORKFLOW}'"

#########################################
# Dockerfiles
#########################################

for image in "${IMAGES[@]}"; do
  df="${IMAGES_DIR}/${image}/Dockerfile"
  assert_true "${image}: Dockerfile exists" test -f "${df}"

  # Every FROM takes its tag from a build arg, never a literal.
  if [[ -f "${df}" ]] && ! grep -Ei '^FROM ' "${df}" | grep -Ev '^FROM [^ ]*:\$\{[A-Z_]+\}( AS [A-Za-z_-]+)?$' | grep -Ev '^FROM [a-z_-]+( AS [A-Za-z_-]+)?$' | grep -q .; then
    pass "${image}: every FROM tag is a build arg"
  else
    fail "${image}: every FROM tag is a build arg" "$(grep -Ei '^FROM ' "${df}" 2>/dev/null | tr '\n' '|')"
  fi

  # Build args carry no defaults, so a value can only come from versions.env.
  assert_true "${image}: ARGs have no default values" file_lacks "${df}" '^ARG [A-Z_]+='

  # Every non-builtin ARG is a key of versions.env.
  missing=""
  if [[ -f "${df}" ]]; then
    for arg in $(dockerfile_args "${df}"); do
      grep -q "^${arg}=" "${VERSIONS}" 2>/dev/null || missing="${missing} ${arg}"
    done
  fi
  if [[ -z "${missing}" ]]; then pass "${image}: every ARG is pinned in versions.env"; else fail "${image}: every ARG is pinned in versions.env" "not in versions.env:${missing}"; fi

  assert_true "${image}: no 'latest' anywhere" file_lacks "${df}" 'latest'
  assert_true "${image}: ships /licenses/" file_has "${df}" '^COPY .* /licenses/'
  assert_true "${image}: the org.opencontainers.image.licenses label points to the licence text" \
    file_has "${df}" 'org\.opencontainers\.image\.licenses="https://www\.oracle\.com/downloads/licenses/oracle-free-license\.html"'
done

ORDS_DF="${IMAGES_DIR}/ords/Dockerfile"
assert_true "ords: the config path is written once" test "$(grep -c '/etc/ords/config' "${ORDS_DF}")" -eq 1
assert_true "ords: ENTRYPOINT takes the config from ORDS_CONFIG" \
  bash -c "grep '^ENTRYPOINT' '${ORDS_DF}' | grep -vq -- '--config'"
assert_true "ords: the ords command is not word-split from a string" file_lacks "${ORDS_DF}" '\$\{?ords\}? '
assert_true "ords: basic connection type" file_has "${ORDS_DF}" 'db\.connectionType basic'
assert_true "ords: proxied PL/SQL gateway, as installed in the DB" file_has "${ORDS_DF}" 'plsql\.gateway\.mode proxied'

RUNNER_DF="${IMAGES_DIR}/runner/Dockerfile"
assert_true "runner: Java comes from the pinned Temurin image" file_has "${RUNNER_DF}" '^COPY --from=(java|eclipse-temurin:\$\{TEMURIN_TAG\})'
assert_true "runner: no floating Debian JRE package" file_lacks "${RUNNER_DF}" 'openjdk-[0-9]+-j'

assert_true "db: built from the full database/free image" \
  file_has "${IMAGES_DIR}/db/Dockerfile" '^FROM container-registry\.oracle\.com/database/free:\$\{DB_VERSION\}'
assert_true "ords: built from database/ords at ORDS_VERSION" \
  file_has "${IMAGES_DIR}/ords/Dockerfile" '^FROM container-registry\.oracle\.com/database/ords:\$\{ORDS_VERSION\}'
assert_true "db: installs the ORDS schema with the same ORDS_VERSION" \
  file_has "${IMAGES_DIR}/db/Dockerfile" '^FROM container-registry\.oracle\.com/database/ords:\$\{ORDS_VERSION\}'
INSTALL="${IMAGES_DIR}/db/install.sh"
assert_true "db install.sh: portable bash shebang" bash -c "head -n 1 '${INSTALL}' | grep -qx '#!/usr/bin/env bash'"
# database/free ships the prebuilt DB as prebuilt-oradata.tar.gz, which only
# startPrebuilt.sh expands into oradata; runOracle.sh alone finds no database.
assert_true "db install.sh: starts the DB through startPrebuilt.sh" file_has "${INSTALL}" '/startPrebuilt\.sh" --nowait'
if [[ -f "${INSTALL}" ]]; then
  start_line=$(grep -n 'startPrebuilt\.sh" --nowait' "${INSTALL}" | head -n 1 | cut -d: -f1)
  link_line=$(grep -n 'readlink -f' "${INSTALL}" | head -n 1 | cut -d: -f1)
  if [[ -n "${start_line}" && -n "${link_line}" && "${start_line}" -lt "${link_line}" ]]; then
    pass "db install.sh: checks the oradata links after the prebuilt DB is expanded"
  else
    fail "db install.sh: checks the oradata links after the prebuilt DB is expanded" "start ${start_line:-?}, readlink ${link_line:-?}"
  fi
fi
assert_true "db install.sh: waits for FREEPDB1 to open READ WRITE" file_has "${INSTALL}" 'v\\?[$]pdbs'
assert_true "db install.sh: waits for FREEPDB1 at the listener" file_has "${INSTALL}" 'lsnrctl status'
assert_true "db install.sh: the wait is bounded" file_has "${INSTALL}" 'for .* in \$\(seq [0-9]+\)'
assert_true "db install.sh: fails the build unless APEX is VALID" file_has "${INSTALL}" "comp_id = 'APEX'"
assert_true "db install.sh: fails the build unless the ORDS schema is the ORDS_VERSION release" \
  bash -c "grep -q 'from ords_metadata.ords_version' '${INSTALL}' && grep -q \"like '\\\${ORDS_VERSION}\" '${INSTALL}'"
assert_true "db install.sh: fails the build unless APEX_PUBLIC_USER is the PL/SQL gateway user" \
  file_has "${INSTALL}" "ords_metadata\\.plsql_gateway_config"
assert_true "db install.sh: fails the build unless utPLSQL reports UTPLSQL_VERSION" \
  bash -c "grep -q 'ut3.ut_utils.gc_version' '${INSTALL}' && grep -q \"like '\\\${UTPLSQL_VERSION\" '${INSTALL}'"
# ut3.ut is invoker rights and neither SYS nor SYSTEM grants INHERIT
# PRIVILEGES (ORA-06598): the version comes from the definer-rights ut_utils.
for script in "${INSTALL}" "${IMAGES_DIR}/smoke.sh"; do
  assert_true "${script##*/}: reads the utPLSQL version without invoker-rights ut3.ut" file_lacks "${script}" 'ut3\.ut\.version'
done
assert_true "db install.sh: fails the build if spfile/orapw are not under oradata" \
  bash -c "grep -q 'readlink -f' '${INSTALL}' && grep -q 'ORACLE_HOME}/dbs' '${INSTALL}'"
# ords install --password-stdin does not leave ORDS_PUBLIC_USER on
# ORDS_PUBLIC_USER_PWD, and the DEFAULT profile would expire it 180 days
# after the build: the ORDS image could no longer log in.
assert_true "db install.sh: sets the ORDS_PUBLIC_USER password the ORDS image uses" \
  file_has "${INSTALL}" 'alter user ords_public_user identified by "\$\{ORDS_PUBLIC_USER_PWD\}"'
assert_true "db install.sh: the ORDS_PUBLIC_USER password never expires" file_has "${INSTALL}" 'password_life_time unlimited'
assert_true "db install.sh: fails the build unless ORDS_PUBLIC_USER logs in with its password" \
  file_has "${INSTALL}" 'sqlplus .*ords_public_user/\$\{ORDS_PUBLIC_USER_PWD\}@'
assert_true "smoke.sh: checks the ORDS_PUBLIC_USER password never expires" \
  bash -c "grep -q \"username = 'ORDS_PUBLIC_USER'\" '${IMAGES_DIR}/smoke.sh' && grep -q 'expiry_date' '${IMAGES_DIR}/smoke.sh'"
assert_true "db Dockerfile: hands ORDS_VERSION to install.sh" file_has "${IMAGES_DIR}/db/Dockerfile" 'ORDS_VERSION="\$\{ORDS_VERSION\}"'
assert_true "runner: not Alpine" file_lacks "${IMAGES_DIR}/runner/Dockerfile" '(alpine|apk add)'
assert_true "the licence text is in the build context" test -s "${IMAGES_DIR}/licenses/oracle-free-use-terms.txt"

#########################################
# No hard-coded pins outside versions.env
#########################################

# Each pinned value may appear only in versions.env (and docs).
while read -r key; do
  value="$(pinned "${key}" 2>/dev/null)"
  [[ -z "${value}" ]] && continue
  hits=""
  for f in "${IMAGES_DIR}"/*/Dockerfile "${IMAGES_DIR}"/*/*.sh "${IMAGES_DIR}"/*/*.sql "${BUILD_SCRIPT}" "${WORKFLOW}" "${DBFLOW_DIR}/tests/compose.yml"; do
    [[ -f "${f}" ]] || continue
    grep -Fq -- "${value}" "${f}" && hits="${hits} ${f#"${DBFLOW_DIR}"/}"
  done
  if [[ -z "${hits}" ]]; then pass "${key} is not hard-coded outside versions.env"; else fail "${key} is not hard-coded outside versions.env" "found in:${hits}"; fi
done < <(sed -n 's/^\([A-Z_]*\)=.*/\1/p' "${VERSIONS}" 2>/dev/null)

#########################################
# tests/images/build.sh: the one place that turns versions.env into build args
#########################################

assert_true "build.sh exists and is executable" test -x "${BUILD_SCRIPT}"
assert_true "build.sh reads tests/versions.env" file_has "${BUILD_SCRIPT}" 'versions\.env'

# Dry run: prints the docker build commands it would run, with every ARG filled.
if [[ -x "${BUILD_SCRIPT}" ]]; then
  dry="$(DRY_RUN=1 "${BUILD_SCRIPT}" all 2>&1)"
  for image in "${IMAGES[@]}"; do
    if grep -q "tests/images/${image}/Dockerfile" <<< "${dry}"; then pass "build.sh dry run builds ${image}"; else fail "build.sh dry run builds ${image}" "${dry}"; fi
    if grep -q -- "dbflow-test-${image}:$(pinned TEST_IMAGES_TAG)" <<< "${dry}"; then pass "build.sh tags ${image} with TEST_IMAGES_TAG"; else fail "build.sh tags ${image} with TEST_IMAGES_TAG"; fi
    df="${IMAGES_DIR}/${image}/Dockerfile"
    [[ -f "${df}" ]] || continue
    for arg in $(dockerfile_args "${df}"); do
      if grep "tests/images/${image}/Dockerfile" <<< "${dry}" | grep -Fq -- "--build-arg ${arg}=$(pinned "${arg}")"; then
        pass "build.sh passes ${arg} from versions.env to ${image}"
      else
        fail "build.sh passes ${arg} from versions.env to ${image}"
      fi
    done
  done
fi

#########################################
# tests/images/smoke.sh: the images run together and meet the acceptance criteria
#########################################

SMOKE="${IMAGES_DIR}/smoke.sh"
assert_true "smoke.sh exists and is executable" test -x "${SMOKE}"
assert_true "smoke.sh: bash shebang and strict mode" \
  bash -c "head -n 1 '${SMOKE}' | grep -qx '#!/usr/bin/env bash' && grep -q 'set -o errexit -o nounset -o pipefail' '${SMOKE}'"
assert_true "smoke.sh: reads versions and image names through build.sh" file_has "${SMOKE}" 'source .*build\.sh'
assert_true "smoke.sh: defaults to the image refs build.sh tags" file_has "${SMOKE}" 'image_ref (db|ords|runner)'
assert_true "smoke.sh: removes its containers and network on exit" \
  bash -c "grep -q 'trap .* EXIT' '${SMOKE}' && grep -q 'docker rm -f' '${SMOKE}' && grep -q 'docker network rm' '${SMOKE}'"
assert_true "smoke.sh: the DB answers to the hostname db" file_has "${SMOKE}" '--network-alias db'
assert_true "smoke.sh: waits for the DB health check" file_has "${SMOKE}" '\.State\.Health\.Status'
assert_true "smoke.sh: the waits are bounded" file_has "${SMOKE}" 'for .* in \$\(seq '
assert_true "smoke.sh: checks APEX is VALID at APEX_VERSION" \
  bash -c "grep -q \"comp_id = 'APEX'\" '${SMOKE}' && grep -q 'APEX_VERSION' '${SMOKE}'"
assert_true "smoke.sh: checks the ORDS schema is at ORDS_VERSION" \
  bash -c "grep -q 'ords_metadata.ords_version' '${SMOKE}' && grep -q 'ORDS_VERSION' '${SMOKE}'"
assert_true "smoke.sh: checks utPLSQL is at UTPLSQL_VERSION" \
  bash -c "grep -q 'ut3.ut_utils.gc_version' '${SMOKE}' && grep -q 'UTPLSQL_VERSION' '${SMOKE}'"
# /ords/ itself goes to the ORDS landing page; /ords/apex is APEX's entry.
# APEX redirects with a session cookie, so curl needs a cookie jar.
assert_true "smoke.sh: ORDS serves APEX to the runner" \
  bash -c "grep -q 'curl .*-L .*-c .* -b ' '${SMOKE}' && grep -q 'ords:8080/ords/apex' '${SMOKE}'"
assert_true "smoke.sh: connects to FREEPDB1 at the host db" file_has "${SMOKE}" '^PDB_URL="//db:1521/FREEPDB1"$'
assert_true "smoke.sh: sqlplus connects from the runner" file_has "${SMOKE}" 'sqlplus.* "system/.*@\$\{PDB_URL\}"'
assert_true "smoke.sh: SQLcl connects from the runner" file_has "${SMOKE}" ' sql -S -L "system/.*@\$\{PDB_URL\}"'
assert_true "smoke.sh: checks /licenses/ in each image" file_has "${SMOKE}" 'ls -A /licenses/'
assert_true "smoke.sh: checks the licence label of each image" file_has "${SMOKE}" 'org\.opencontainers\.image\.licenses'
assert_true "smoke.sh: exits non-zero on any failed check" file_has "${SMOKE}" 'failures'

#########################################
# .github/workflows/test-images.yml
#########################################

# Each arch builds locally, smoke-tests the set and only then pushes it.
assert_true "build.sh --push pushes the built images" \
  bash -c "DRY_RUN=1 '${BUILD_SCRIPT}' --push all | grep -q '^docker push .*dbflow-test-db:'"
assert_true "workflow: builds without pushing" bash -c "! grep -q 'PUSH: ' '${WORKFLOW}'"
assert_true "workflow: smoke-tests each arch" file_has "${WORKFLOW}" 'tests/images/smoke\.sh'
if [[ -f "${WORKFLOW}" ]]; then
  build_all_line=$(grep -n 'tests/images/build\.sh all' "${WORKFLOW}" | head -n 1 | cut -d: -f1)
  smoke_line=$(grep -n 'tests/images/smoke\.sh' "${WORKFLOW}" | head -n 1 | cut -d: -f1)
  push_line=$(grep -n 'tests/images/build\.sh --push' "${WORKFLOW}" | head -n 1 | cut -d: -f1)
  if [[ -n "${build_all_line}" && -n "${smoke_line}" && -n "${push_line}" \
        && "${build_all_line}" -lt "${smoke_line}" && "${smoke_line}" -lt "${push_line}" ]]; then
    pass "workflow: build, then smoke, then push"
  else
    fail "workflow: build, then smoke, then push" "build ${build_all_line:-?}, smoke ${smoke_line:-?}, push ${push_line:-?}"
  fi
fi

assert_true "workflow exists" test -f "${WORKFLOW}"
assert_true "workflow: workflow_dispatch trigger" file_has "${WORKFLOW}" '^  workflow_dispatch:'
assert_true "workflow: push trigger on develop" file_has "${WORKFLOW}" '^      - develop$'
assert_true "workflow: path filter on tests/versions.env" file_has "${WORKFLOW}" "^      - ['\"]?tests/versions\\.env['\"]?$"
assert_true "workflow: path filter on the image Dockerfiles" file_has "${WORKFLOW}" "^      - ['\"]?tests/images/\\*\\*/Dockerfile['\"]?$"
assert_true "workflow: amd64 on ubuntu-24.04" file_has "${WORKFLOW}" 'ubuntu-24\.04[^-]|ubuntu-24\.04$'
assert_true "workflow: arm64 on the native ubuntu-24.04-arm runner" file_has "${WORKFLOW}" 'ubuntu-24\.04-arm'
assert_true "workflow: no QEMU emulation" file_lacks "${WORKFLOW}" '(setup-qemu|qemu)'
assert_true "workflow: frees disk before building" file_has "${WORKFLOW}" '[Ff]ree disk'
assert_true "workflow: builds through tests/images/build.sh" file_has "${WORKFLOW}" 'tests/images/build\.sh'
assert_true "workflow: reads tests/versions.env" file_has "${WORKFLOW}" 'tests/versions\.env'
assert_true "workflow: pushes to ghcr.io" file_has "${WORKFLOW}" 'ghcr\.io'
assert_true "workflow: may write packages" file_has "${WORKFLOW}" 'packages: write'
assert_true "workflow: tags with TEST_IMAGES_TAG" file_has "${WORKFLOW}" 'TEST_IMAGES_TAG'
assert_true "workflow: reads the tag through build.sh --tag" file_has "${WORKFLOW}" 'tests/images/build\.sh --tag'
assert_true "workflow: does not parse versions.env itself" file_lacks "${WORKFLOW}" 'sed .*versions\.env'
assert_true "workflow: takes the image list from build.sh --images" file_has "${WORKFLOW}" 'tests/images/build\.sh --images'
assert_true "workflow: no hard-coded image list" file_lacks "${WORKFLOW}" 'for image in db ords runner'
# A published tag is never overwritten: the workflow checks GHCR for the tag
# before building, and only an explicit dispatch with force rebuilds it.
assert_true "workflow: dispatch has a boolean force input" \
  bash -c "grep -A6 '^  workflow_dispatch:' '${WORKFLOW}' | grep -q 'force:' && grep -A10 '^  workflow_dispatch:' '${WORKFLOW}' | grep -q 'type: boolean'"
assert_true "workflow: checks whether the tag already exists on GHCR" file_has "${WORKFLOW}" '(manifest inspect|imagetools inspect)'
assert_true "workflow: build waits for the tag check" file_has "${WORKFLOW}" 'needs: (check|\[check)'
if [[ -f "${WORKFLOW}" ]]; then
  check_line=$(grep -nE '(manifest inspect|imagetools inspect)' "${WORKFLOW}" | head -n 1 | cut -d: -f1)
  build_all_line=$(grep -n 'tests/images/build\.sh all' "${WORKFLOW}" | head -n 1 | cut -d: -f1)
  if [[ -n "${check_line}" && -n "${build_all_line}" && "${check_line}" -lt "${build_all_line}" ]]; then
    pass "workflow: the tag check comes before the build"
  else
    fail "workflow: the tag check comes before the build" "check at ${check_line:-?}, build at ${build_all_line:-?}"
  fi
fi
assert_true "workflow: also tags latest" file_has "${WORKFLOW}" ':latest'
assert_true "workflow: merges both arches into one manifest" file_has "${WORKFLOW}" 'imagetools create'
assert_true "workflow: needs no secrets but GITHUB_TOKEN" \
  bash -c "! grep -Eo 'secrets\\.[A-Za-z_]+' '${WORKFLOW}' | grep -v 'secrets.GITHUB_TOKEN' | grep -q ."
# The free-disk step must come before the first build step in each job.
if [[ -f "${WORKFLOW}" ]]; then
  free_line=$(grep -n '[Ff]ree disk' "${WORKFLOW}" | head -n 1 | cut -d: -f1)
  build_line=$(grep -n 'tests/images/build\.sh all' "${WORKFLOW}" | grep -v '^[0-9]*: *#' | head -n 1 | cut -d: -f1)
  if [[ -n "${free_line}" && -n "${build_line}" && "${free_line}" -lt "${build_line}" ]]; then
    pass "workflow: disk is freed before the build"
  else
    fail "workflow: disk is freed before the build" "free at ${free_line:-?}, build at ${build_line:-?}"
  fi
fi

#########################################
# tests/README.md
#########################################

assert_true "README: Oracle Free Use Terms notice" file_has "${README}" 'Oracle Free Use Terms'
assert_true "README: points to /licenses/" file_has "${README}" '/licenses/'
assert_true "README: passwords are fixed, non-secret test values" file_has "${README}" '[Nn]ot (a )?secret'
# GITHUB_TOKEN cannot make a package public: that is a one-time manual step.
assert_true "README: making the GHCR packages public is a manual step" file_has "${README}" 'Change visibility'
assert_true "README: does not claim the packages are simply public" file_lacks "${README}" 'packages are public, so'
assert_true "README: explains the overwrite guard and force" file_has "${README}" 'the .force. input'

# tests/compose.yml (#70) runs the set under the pinned tag; ORDS expects the DB as db.
COMPOSE_FILE="${IMAGES_DIR}/../compose.yml"
assert_true "compose.yml: names its DB service db" file_has "${COMPOSE_FILE}" '^  db:$'
for image in db ords runner; do
  assert_true "compose.yml: ${image} runs the image at TEST_IMAGES_TAG" \
    file_has "${COMPOSE_FILE}" "dbflow-test-\\}${image}:\\\$\\{TEST_IMAGES_TAG"
done
assert_true "compose.yml: hard-codes no version" file_lacks "${COMPOSE_FILE}" '[0-9]+\.[0-9]+\.[0-9]'

echo
echo "${passes} passed, ${failures} failed"
[[ ${failures} -eq 0 ]]
