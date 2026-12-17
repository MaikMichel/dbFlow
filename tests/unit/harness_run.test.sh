#!/usr/bin/env bash
# Unit tests for the argument handling of the Docker test harness (#70):
# which test cases `tests/run.sh <case> | --smoke | --all | <list>` selects,
# checked through `--list`, which prints the selection and starts nothing.
# Also checks the case files themselves (tests/cases/*.env).
# No database and no Docker needed.
#
#   bash tests/unit/harness_run.test.sh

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

assert_ne() {
  local name=$1 unexpected=$2 actual=$3
  if [[ "${unexpected}" != "${actual}" ]]; then pass "${name}"; else fail "${name}" "did not expect '${unexpected}'"; fi
}

# list <args>... : runs run.sh --list <args>, sets $out (stdout, one case per line) and $rc
list() {
  out="$(bash "${RUN}" --list "$@" 2>/dev/null)"
  rc=$?
}

# value of KEY in a case file
case_value() {
  sed -n "s/^$2=//p" "${CASES_DIR}/$1.env" | head -n 1
}

ALL_CASES="flex-sqlnet-sql
flex-sqlnet-sqlplus
multi-sqlnet-sql
multi-sqlnet-sqlplus
single-rest-oauth
single-rest-token
single-sqlnet-sql
single-sqlnet-sqlplus"

#########################################
# case selection
#########################################

list --all
assert_eq "--all exits 0" "0" "${rc}"
assert_eq "--all selects every test case, sorted" "${ALL_CASES}" "${out}"

list --smoke
assert_eq "--smoke exits 0" "0" "${rc}"
assert_eq "--smoke selects the SMOKE=YES cases" "single-rest-token
single-sqlnet-sqlplus" "${out}"

list single-sqlnet-sql
assert_eq "one case name selects that case" "single-sqlnet-sql" "${out}"

list multi-sqlnet-sql,single-sqlnet-sqlplus
assert_eq "a comma-separated list selects those cases, in the given order" "multi-sqlnet-sql
single-sqlnet-sqlplus" "${out}"

list smoke
assert_eq "'smoke' without dashes works like --smoke (workflow_dispatch value)" "single-rest-token
single-sqlnet-sqlplus" "${out}"

list all
assert_eq "'all' without dashes works like --all" "${ALL_CASES}" "${out}"

list single-sqlnet-sqlplus,single-sqlnet-sqlplus
assert_eq "a case listed twice runs once" "single-sqlnet-sqlplus" "${out}"

list no-such-case
assert_eq "an unknown case exits 2" "2" "${rc}"
assert_eq "an unknown case selects nothing" "" "${out}"

list single-sqlnet-sql,no-such-case
assert_eq "an unknown case in a list exits 2" "2" "${rc}"

list ../versions
assert_eq "a path is no case name" "2" "${rc}"

out="$(bash "${RUN}" 2>&1)"
rc=$?
assert_eq "no argument exits 2" "2" "${rc}"
[[ "${out}" == *"usage"* ]] && pass "no argument prints the usage" || fail "no argument prints the usage" "${out}"

out="$(bash "${RUN}" --help 2>&1)"
rc=$?
assert_eq "--help exits 0" "0" "${rc}"

out="$(bash "${RUN}" --bogus 2>&1)"
rc=$?
assert_eq "an unknown option exits 2" "2" "${rc}"

out="$(bash "${RUN}" single-sqlnet-sql multi-sqlnet-sql 2>&1)"
rc=$?
assert_eq "more than one argument exits 2 (use a comma-separated list)" "2" "${rc}"

#########################################
# case files
#########################################

projects=()
for file in "${CASES_DIR}"/*.env; do
  name="$(basename "${file}" .env)"
  bad="$(grep -Ev -e '^#' -e '^$' -e '^[A-Z_]+=[^ "'"'"']*$' "${file}" 2>&1)"
  assert_eq "${name}: plain KEY=value lines only" "" "${bad}"
  for key in PROJECT PROJECT_MODE CONN_MODE SQLCLI DB_APP_USER WORKSPACE APP_ID SMOKE; do
    [[ -n "$(case_value "${name}" "${key}")" ]] || fail "${name}: sets ${key}"
  done
  projects+=( "$(case_value "${name}" PROJECT)" )

  mode="$(case_value "${name}" PROJECT_MODE)"
  conn="$(case_value "${name}" CONN_MODE)"
  cli="$(case_value "${name}" SQLCLI)"
  expected_name="$(echo "${mode}" | tr '[:upper:]' '[:lower:]')-$(echo "${conn}" | tr '[:upper:]' '[:lower:]')"
  if [[ ${conn} == "REST" ]]; then
    expected_name+="-$(case_value "${name}" REST_AUTH)"
  else
    expected_name+="-${cli}"
  fi
  assert_eq "${name}: the file name matches mode, connection and client/auth" "${expected_name}" "${name}"
done
dupes="$(printf '%s\n' "${projects[@]}" | sort | uniq -d)"
assert_eq "every case has its own project name" "" "${dupes}"

app_ids="$(for f in "${CASES_DIR}"/*.env; do sed -n 's/^APP_ID=//p' "${f}"; done | sort | uniq -d)"
assert_eq "every case has its own APP_ID" "" "${app_ids}"

assert_eq "only single-sqlnet-sqlplus runs release.sh" "single-sqlnet-sqlplus" \
  "$(grep -l '^RELEASE=YES' "${CASES_DIR}"/*.env | xargs -n 1 basename | sed 's/\.env$//')"

#########################################
echo
echo "${passes} passed, ${failures} failed"
[[ ${failures} -eq 0 ]]
