#!/usr/bin/env bash
# Unit tests for the helpers of .github/workflows/harness.yml (#72), which keep
# the workflow's logic out of its YAML:
#   tests/ci/matrix.sh   which test cases a run selects, as the JSON matrix
#   tests/ci/nightly.sh  whether a nightly runs (develop changed since the last
#                        green nightly), with a stubbed gh
#   tests/ci/verdict.sh  the aggregate check `harness` over the job results
# No database, no Docker and no network needed.
#
#   bash tests/unit/harness_ci.test.sh

DBFLOW_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
CI_DIR="${DBFLOW_DIR}/tests/ci"

failures=0
passes=0

pass() { passes=$((passes + 1)); echo "ok   - $1"; }
fail() { failures=$((failures + 1)); echo "FAIL - $1"; if [[ -n "${2:-}" ]]; then echo "       $2"; fi; }

assert_eq() {
  local name=$1 expected=$2 actual=$3
  if [[ "${expected}" == "${actual}" ]]; then pass "${name}"; else fail "${name}" "expected '${expected}', got '${actual}'"; fi
}

# matrix <event> [<cases>] : runs matrix.sh, sets $out (stdout) and $rc
matrix() {
  out="$(bash "${CI_DIR}/matrix.sh" "$@" 2>/dev/null)"
  rc=$?
}

ALL_JSON='["flex-sqlnet-sql","flex-sqlnet-sqlplus","multi-sqlnet-sql","multi-sqlnet-sqlplus","single-rest-oauth","single-rest-token","single-sqlnet-sql","single-sqlnet-sqlplus"]'
SMOKE_JSON='["single-rest-token","single-sqlnet-sqlplus"]'

#########################################
# matrix.sh: the case list of a run
#########################################

matrix push
assert_eq "push: exits 0" "0" "${rc}"
assert_eq "push: the smoke run (SMOKE=YES cases)" "${SMOKE_JSON}" "${out}"

matrix pull_request
assert_eq "pull_request: the full matrix" "${ALL_JSON}" "${out}"

matrix schedule
assert_eq "schedule: the full matrix" "${ALL_JSON}" "${out}"

matrix workflow_dispatch "single-sqlnet-sql,multi-sqlnet-sql"
assert_eq "dispatch with a list: exits 0" "0" "${rc}"
assert_eq "dispatch with a list: only those cases, in that order" '["single-sqlnet-sql","multi-sqlnet-sql"]' "${out}"

matrix workflow_dispatch all
assert_eq "dispatch all: the full matrix" "${ALL_JSON}" "${out}"

matrix workflow_dispatch smoke
assert_eq "dispatch smoke: the smoke run" "${SMOKE_JSON}" "${out}"

matrix workflow_dispatch ""
assert_eq "dispatch without cases: the smoke run" "${SMOKE_JSON}" "${out}"

matrix workflow_dispatch "single-sqlnet-sql,no-such-case"
assert_eq "dispatch with an unknown case: exits 2" "2" "${rc}"
assert_eq "dispatch with an unknown case: prints no matrix" "" "${out}"

matrix workflow_dispatch "--all"
assert_eq "dispatch with run.sh's --all also works" "${ALL_JSON}" "${out}"

matrix workflow_dispatch '$(touch /tmp/x)'
assert_eq "dispatch with shell code: exits 2" "2" "${rc}"

matrix release
assert_eq "an unknown event: exits 2" "2" "${rc}"
assert_eq "an unknown event: prints no matrix" "" "${out}"

# a tests/cases/ without SMOKE=YES cases: a copy of tests/ with one case
EMPTY_ROOT="$(mktemp -d)"
trap 'rm -rf "${EMPTY_ROOT}"' EXIT
mkdir -p "${EMPTY_ROOT}/tests/cases" "${EMPTY_ROOT}/tests/ci" "${EMPTY_ROOT}/tests/lib"
cp "${DBFLOW_DIR}/tests/run.sh" "${EMPTY_ROOT}/tests/"
cp "${DBFLOW_DIR}/tests/lib/common.sh" "${EMPTY_ROOT}/tests/lib/"
cp "${CI_DIR}/matrix.sh" "${EMPTY_ROOT}/tests/ci/"
grep -v '^SMOKE=' "${DBFLOW_DIR}/tests/cases/single-sqlnet-sql.env" > "${EMPTY_ROOT}/tests/cases/single-sqlnet-sql.env"
out="$(bash "${EMPTY_ROOT}/tests/ci/matrix.sh" push 2>/dev/null)"
rc=$?
assert_eq "no SMOKE=YES case: exits 2, no empty matrix" "2" "${rc}"
assert_eq "no SMOKE=YES case: prints nothing" "" "${out}"

#########################################
echo
echo "${passes} passed, ${failures} failed"
[[ ${failures} -eq 0 ]]
