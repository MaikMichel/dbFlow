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
IMAGES="db ords runner"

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

# value of KEY in versions.env (plain KEY=value lines, no quoting)
pinned() { [[ -f "${VERSIONS}" ]] && sed -n "s/^$1=//p" "${VERSIONS}" | head -n 1; }

#########################################
# tests/versions.env
#########################################

REQUIRED_KEYS="DB_VERSION APEX_VERSION ORDS_VERSION UTPLSQL_VERSION
INSTANTCLIENT_VERSION INSTANTCLIENT_DIR SQLCL_VERSION RUNNER_BASE_TAG
TEST_IMAGES_TAG DB_SYS_PWD ORDS_PUBLIC_USER_PWD APEX_ADMIN_PWD"

assert_true "tests/versions.env exists" test -f "${VERSIONS}"

for key in ${REQUIRED_KEYS}; do
  value="$(pinned "${key}")"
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
  value="$(pinned "${key}")"
  if [[ -n "${value}" && "${tag}" == *"${value}"* ]]; then
    pass "TEST_IMAGES_TAG names ${key}"
  else
    fail "TEST_IMAGES_TAG names ${key}" "tag '${tag}', ${key} '${value}'"
  fi
done
utplsql="$(pinned UTPLSQL_VERSION)"
if [[ -n "${utplsql}" && "${tag}" == *"${utplsql#v}"* ]]; then pass "TEST_IMAGES_TAG names UTPLSQL_VERSION"; else fail "TEST_IMAGES_TAG names UTPLSQL_VERSION" "tag '${tag}'"; fi

runner_base="$(pinned RUNNER_BASE_TAG)"
if [[ -n "${runner_base}" && "${runner_base}" != *alpine* ]]; then pass "runner base tag is glibc (not Alpine)"; else fail "runner base tag is glibc (not Alpine)" "${runner_base}"; fi

#########################################
# Dockerfiles
#########################################

for image in ${IMAGES}; do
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
    for arg in $(sed -n 's/^ARG \([A-Z_]*\).*/\1/p' "${df}" | sort -u); do
      case "${arg}" in TARGETARCH|TARGETPLATFORM|TARGETOS|BUILDPLATFORM) continue ;; esac
      grep -q "^${arg}=" "${VERSIONS}" 2>/dev/null || missing="${missing} ${arg}"
    done
  fi
  if [[ -z "${missing}" ]]; then pass "${image}: every ARG is pinned in versions.env"; else fail "${image}: every ARG is pinned in versions.env" "not in versions.env:${missing}"; fi

  assert_true "${image}: no 'latest' anywhere" file_lacks "${df}" 'latest'
  assert_true "${image}: ships /licenses/" file_has "${df}" '^COPY .* /licenses/'
  assert_true "${image}: carries the org.opencontainers.image.licenses label" \
    file_has "${df}" 'org\.opencontainers\.image\.licenses='
done

assert_true "db: built from the full database/free image" \
  file_has "${IMAGES_DIR}/db/Dockerfile" '^FROM container-registry\.oracle\.com/database/free:\$\{DB_VERSION\}'
assert_true "ords: built from database/ords at ORDS_VERSION" \
  file_has "${IMAGES_DIR}/ords/Dockerfile" '^FROM container-registry\.oracle\.com/database/ords:\$\{ORDS_VERSION\}'
assert_true "db: installs the ORDS schema with the same ORDS_VERSION" \
  file_has "${IMAGES_DIR}/db/Dockerfile" '^FROM container-registry\.oracle\.com/database/ords:\$\{ORDS_VERSION\}'
assert_true "runner: not Alpine" file_lacks "${IMAGES_DIR}/runner/Dockerfile" '(alpine|apk add)'
assert_true "the licence text is in the build context" test -s "${IMAGES_DIR}/licenses/oracle-free-use-terms.txt"

#########################################
# No hard-coded pins outside versions.env
#########################################

# Each pinned value may appear only in versions.env (and docs).
for key in DB_VERSION APEX_VERSION ORDS_VERSION UTPLSQL_VERSION INSTANTCLIENT_VERSION INSTANTCLIENT_DIR \
           SQLCL_VERSION RUNNER_BASE_TAG TEST_IMAGES_TAG DB_SYS_PWD ORDS_PUBLIC_USER_PWD APEX_ADMIN_PWD; do
  value="$(pinned "${key}")"
  [[ -z "${value}" ]] && continue
  hits=""
  for f in "${IMAGES_DIR}"/*/Dockerfile "${IMAGES_DIR}"/*/*.sh "${IMAGES_DIR}"/*/*.sql "${BUILD_SCRIPT}" "${WORKFLOW}" "${DBFLOW_DIR}/tests/compose.yml"; do
    [[ -f "${f}" ]] || continue
    grep -Fq -- "${value}" "${f}" && hits="${hits} ${f#"${DBFLOW_DIR}"/}"
  done
  if [[ -z "${hits}" ]]; then pass "${key} is not hard-coded outside versions.env"; else fail "${key} is not hard-coded outside versions.env" "found in:${hits}"; fi
done

#########################################
# tests/images/build.sh: the one place that turns versions.env into build args
#########################################

assert_true "build.sh exists and is executable" test -x "${BUILD_SCRIPT}"
assert_true "build.sh reads tests/versions.env" file_has "${BUILD_SCRIPT}" 'versions\.env'

# Dry run: prints the docker build commands it would run, with every ARG filled.
if [[ -x "${BUILD_SCRIPT}" ]]; then
  dry="$(DRY_RUN=1 "${BUILD_SCRIPT}" all 2>&1)"
  for image in ${IMAGES}; do
    if grep -q "tests/images/${image}/Dockerfile" <<< "${dry}"; then pass "build.sh dry run builds ${image}"; else fail "build.sh dry run builds ${image}" "${dry}"; fi
    if grep -q -- "dbflow-test-${image}:$(pinned TEST_IMAGES_TAG)" <<< "${dry}"; then pass "build.sh tags ${image} with TEST_IMAGES_TAG"; else fail "build.sh tags ${image} with TEST_IMAGES_TAG"; fi
    df="${IMAGES_DIR}/${image}/Dockerfile"
    [[ -f "${df}" ]] || continue
    for arg in $(sed -n 's/^ARG \([A-Z_]*\).*/\1/p' "${df}" | sort -u); do
      case "${arg}" in TARGETARCH|TARGETPLATFORM|TARGETOS|BUILDPLATFORM) continue ;; esac
      if grep "tests/images/${image}/Dockerfile" <<< "${dry}" | grep -Fq -- "--build-arg ${arg}=$(pinned "${arg}")"; then
        pass "build.sh passes ${arg} from versions.env to ${image}"
      else
        fail "build.sh passes ${arg} from versions.env to ${image}"
      fi
    done
  done
fi

#########################################
# .github/workflows/test-images.yml
#########################################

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
assert_true "workflow: also tags latest" file_has "${WORKFLOW}" ':latest'
assert_true "workflow: merges both arches into one manifest" file_has "${WORKFLOW}" 'imagetools create'
assert_true "workflow: needs no secrets but GITHUB_TOKEN" \
  bash -c "! grep -Eo 'secrets\\.[A-Za-z_]+' '${WORKFLOW}' | grep -v 'secrets.GITHUB_TOKEN' | grep -q ."
# The free-disk step must come before the first build step in each job.
if [[ -f "${WORKFLOW}" ]]; then
  free_line=$(grep -n '[Ff]ree disk' "${WORKFLOW}" | head -n 1 | cut -d: -f1)
  build_line=$(grep -n 'tests/images/build\.sh' "${WORKFLOW}" | grep -v '^[0-9]*: *#' | head -n 1 | cut -d: -f1)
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

echo
echo "${passes} passed, ${failures} failed"
[[ ${failures} -eq 0 ]]
