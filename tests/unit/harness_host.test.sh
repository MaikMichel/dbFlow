#!/usr/bin/env bash
# Unit tests for the host run of the Docker test harness (#79):
# `tests/run.sh --host <selection>` runs dbFlow on the host against the
# compose DB/ORDS. Checks the preflight (tests/lib/host.sh: host_missing_tools,
# and through run.sh with a tool removed from the PATH), the summary for the
# sign-off and the argument handling. No database and no Docker needed.
#
#   bash tests/unit/harness_host.test.sh

DBFLOW_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
RUN="${DBFLOW_DIR}/tests/run.sh"
CASES_DIR="${DBFLOW_DIR}/tests/cases"

failures=0
passes=0

pass() { passes=$((passes + 1)); echo "ok   - $1"; }
fail() { failures=$((failures + 1)); echo "FAIL - $1"; if [[ -n "${2:-}" ]]; then echo "       $2"; fi; }

assert_eq() {
  local name=$1 expected=$2 actual=$3
  if [[ "${expected}" == "${actual}" ]]; then pass "${name}"; else fail "${name}" "expected '${expected}', got '${actual}'"; fi
}

assert_contains() {
  local name=$1 needle=$2 haystack=$3
  if [[ "${haystack}" == *"${needle}"* ]]; then pass "${name}"; else fail "${name}" "'${needle}' not in: ${haystack}"; fi
}

# shellcheck source=../lib/common.sh
source "${DBFLOW_DIR}/tests/lib/common.sh"
# shellcheck source=../lib/host.sh
source "${DBFLOW_DIR}/tests/lib/host.sh"

ROOT="$(mktemp -d "${TMPDIR:-/tmp}/harness_host.XXXXXX")"
trap 'rm -rf "${ROOT}"' EXIT

# tools_dir <name> <tool>... : a folder with an executable stub per tool, and
# the sed and head that case_value needs
tools_dir() {
  local dir="${ROOT}/$1" tool
  shift
  mkdir -p "${dir}"
  ln -sf "$(command -v sed)" "${dir}/sed"
  ln -sf "$(command -v head)" "${dir}/head"
  for tool in "$@"; do
    printf '#!/bin/sh\nexit 0\n' > "${dir}/${tool}"
    chmod +x "${dir}/${tool}"
  done
  echo "${dir}"
}

#########################################
# host_missing_tools <case-file>...
#########################################

all="$(tools_dir all rsync curl jq zip git sqlplus sql)"
assert_eq "every tool there: nothing missing" "" \
  "$(PATH="${all}" host_missing_tools "${CASES_DIR}/single-sqlnet-sqlplus.env")"

nojq="$(tools_dir nojq rsync curl zip git sqlplus)"
assert_eq "jq missing: named" "jq" \
  "$(PATH="${nojq}" host_missing_tools "${CASES_DIR}/single-sqlnet-sqlplus.env")"

nosql="$(tools_dir nosql rsync curl jq zip git sqlplus)"
assert_eq "a sqlplus case does not need SQLcl" "" \
  "$(PATH="${nosql}" host_missing_tools "${CASES_DIR}/single-sqlnet-sqlplus.env")"
assert_eq "a SQLcl case needs sql" "sql" \
  "$(PATH="${nosql}" host_missing_tools "${CASES_DIR}/single-sqlnet-sql.env")"

nosqlplus="$(tools_dir nosqlplus rsync curl jq zip git sql)"
assert_eq "a SQLcl case needs sqlplus too: the harness's own checks use it" "sqlplus" \
  "$(PATH="${nosqlplus}" host_missing_tools "${CASES_DIR}/single-sqlnet-sql.env")"

assert_eq "several missing: each named once, in a fixed order" "rsync curl jq zip git sqlplus sql" \
  "$(PATH="$(tools_dir none)" host_missing_tools "${CASES_DIR}/single-sqlnet-sql.env" "${CASES_DIR}/flex-sqlnet-sql.env" | tr '\n' ' ' | sed 's/ $//')"

#########################################
# host_summary <results-root> <sha> <os> <bash> <date> <case>...
#########################################

results="${ROOT}/work"
mkdir -p "${results}/single-sqlnet-sqlplus/steps" "${results}/single-rest-token/steps"
printf '%s\n' "ok:1:generate the project" "ok:2:fixture v1" > "${results}/single-sqlnet-sqlplus/steps/results.txt"
printf '%s\n' "ok:1:generate the project" "FAIL:13:canary" "SKIP:2:fixture v1" > "${results}/single-rest-token/steps/results.txt"

summary="$(host_summary "${results}" "abc1234" "macOS 26.1 (25B78)" "GNU bash, version 3.2.57(1)-release" "2026-12-21" \
  single-sqlnet-sqlplus single-rest-token)"
assert_contains "summary: the commit SHA" "abc1234" "${summary}"
assert_contains "summary: the OS and its version" "macOS 26.1 (25B78)" "${summary}"
assert_contains "summary: the bash version" "GNU bash, version 3.2.57(1)-release" "${summary}"
assert_contains "summary: the date" "2026-12-21" "${summary}"
assert_contains "summary: a passed step" "| single-sqlnet-sqlplus | 2 | fixture v1 | PASS |" "${summary}"
assert_contains "summary: a failed step" "| single-rest-token | 13 | canary | FAIL |" "${summary}"
assert_contains "summary: a skipped step" "| single-rest-token | 2 | fixture v1 | SKIP |" "${summary}"
assert_contains "summary: a failed step fails the run" "Result: FAIL" "${summary}"

assert_contains "a case without step results counts as failed" "| single-sqlnet-sql | - | no step results | FAIL |" \
  "$(host_summary "${results}" sha os bash date single-sqlnet-sql)"
assert_contains "every step passed: the run passes" "Result: PASS" \
  "$(host_summary "${results}" sha os bash date single-sqlnet-sqlplus)"

#########################################
# run.sh --host
#########################################

out="$(bash "${RUN}" --list --host --smoke 2>&1)"
assert_eq "--host selects the same cases (no macOS case files)" "single-rest-token
single-sqlnet-sqlplus" "${out}"

# a PATH with every tool of /usr/bin and /bin but the one removed, and a
# docker stub that records any call: the preflight must stop before it
pathdir() {
  local dir="${ROOT}/path-$1" f
  mkdir -p "${dir}"
  for f in /usr/bin/* /bin/*; do
    [[ "$(basename "${f}")" == "$1" || -e "${dir}/$(basename "${f}")" ]] || ln -s "${f}" "${dir}/$(basename "${f}")"
  done
  for f in rsync curl jq zip git sqlplus; do
    [[ "${f}" == "$1" || -e "${dir}/${f}" ]] || { printf '#!/bin/sh\nexit 0\n' > "${dir}/${f}"; chmod +x "${dir}/${f}"; }
  done
  rm -f "${dir}/docker" "${dir}/docker-compose"
  printf '#!/bin/sh\necho "docker $*" >> "%s/docker-calls"\nexit 1\n' "${ROOT}" > "${dir}/docker"
  chmod +x "${dir}/docker"
  echo "${dir}"
}

for tool in jq rsync sqlplus; do
  rm -f "${ROOT}/docker-calls"
  out="$(PATH="$(pathdir "${tool}")" HARNESS_OUT="${ROOT}/out" bash "${RUN}" --host --smoke 2>&1)"
  rc=$?
  assert_eq "--host without ${tool}: exits 1" "1" "${rc}"
  assert_contains "--host without ${tool}: names it" "missing on this host: ${tool}" "${out}"
  assert_eq "--host without ${tool}: stops before Docker or any step" "" "$(cat "${ROOT}/docker-calls" 2>/dev/null)"
done

#########################################
# case.sh on the host: a sandbox tests/ with case.sh and the real common.sh,
# every other lib a stub whose steps record nothing (the bash 3.2 nounset
# guard for an empty ASSERT_RESULTS) and fail (the failure folder)
#########################################

sandbox="${ROOT}/sandbox/tests"
mkdir -p "${sandbox}/lib" "${sandbox}/cases"
cp "${DBFLOW_DIR}/tests/lib/case.sh" "${DBFLOW_DIR}/tests/lib/common.sh" "${sandbox}/lib/"
printf 'ASSERT_RESULTS=()\nassert_next() { return 1; }\nassert_step() { return 1; }\n' > "${sandbox}/lib/assert.sh"
printf 'fixture_schemas() { echo "d l a"; }\n' > "${sandbox}/lib/fixture.sh"
for lib in deploy_log rest single steps; do : > "${sandbox}/lib/${lib}.sh"; done
printf 'PROJECT=demo\nPROJECT_MODE=MULTI\nCONN_MODE=SQLNET\nSQLCLI=sqlplus\nRELEASE=NO\n' > "${sandbox}/cases/stub.env"

for shell in bash /bin/bash; do
  rm -rf "${ROOT}/work" "${ROOT}/caseout"
  out="$(HARNESS_HOST_RUN=YES HARNESS_WORK="${ROOT}/work" HARNESS_CASE_OUT="${ROOT}/caseout" \
    "${shell}" "${sandbox}/lib/case.sh" stub 2>&1 < /dev/null)"
  rc=$?
  assert_eq "case.sh (${shell}): a failed step exits 1" "1" "${rc}"
  assert_eq "case.sh (${shell}): no step recorded is no unbound variable" "" \
    "$(echo "${out}" | grep 'unbound variable')"
  assert_eq "case.sh (${shell}): results.txt is written, empty" "YES" \
    "$([[ -f "${ROOT}/work/stub/steps/results.txt" && ! -s "${ROOT}/work/stub/steps/results.txt" ]] && echo YES || echo NO)"
  assert_eq "case.sh (${shell}): the host run copies the work folder to the failure folder" "YES" \
    "$([[ -d "${ROOT}/caseout/stub/steps" ]] && echo YES || echo NO)"
done

assert_eq "run.sh --host tells case.sh it runs on the host" "1" \
  "$(grep -c 'HARNESS_HOST_RUN=YES' "${RUN}")"
assert_eq "case.sh tells the host run by HARNESS_HOST_RUN, not by HARNESS_CASE_OUT" "0" \
  "$(grep -c 'n "${HARNESS_CASE_OUT' "${DBFLOW_DIR}/tests/lib/case.sh")"
assert_eq "run.sh --host passes a normalised HARNESS_DBFLOW" "0" \
  "$(grep -c 'HARNESS_DBFLOW="${TESTS_DIR}/.."' "${RUN}")"

#########################################
echo
echo "${passes} passed, ${failures} failed"
[[ ${failures} -eq 0 ]]
