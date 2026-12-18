#!/usr/bin/env bash
# Unit tests for the stub fixture renderer of the Docker test harness (#70),
# tests/lib/fixture.sh: which schema folders a case's SCHEMAS value names, and
# that a fixture version goes into those folders.
# No database and no Docker needed.
#
#   bash tests/unit/harness_fixture.test.sh

DBFLOW_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/harness_fixture.XXXXXX")"
trap 'rm -rf "${WORK}"' EXIT

# shellcheck source=../lib/fixture.sh
source "${DBFLOW_DIR}/tests/lib/fixture.sh"

failures=0
passes=0

pass() { passes=$((passes + 1)); echo "ok   - $1"; }
fail() { failures=$((failures + 1)); echo "FAIL - $1"; if [[ -n "${2:-}" ]]; then echo "       $2"; fi; }

assert_eq() {
  local name=$1 expected=$2 actual=$3
  if [[ "${expected}" == "${actual}" ]]; then pass "${name}"; else fail "${name}" "expected '${expected}', got '${actual}'"; fi
}

#########################################
# fixture_schemas <schemas>
#########################################

assert_eq "three schemas are the data, logic and app schema" "t_data t_logic t_app" "$(fixture_schemas t_data,t_logic,t_app)"
assert_eq "one schema serves data, logic and app" "t_one t_one t_one" "$(fixture_schemas t_one)"

fixture_schemas t_a,t_b > /dev/null 2>&1
assert_eq "two schemas are an error" "1" "$?"
fixture_schemas "" > /dev/null 2>&1
assert_eq "no schema is an error" "1" "$?"

#########################################
# fixture_render <version> <schemas> <project-dir>
#########################################

mkdir -p "${WORK}/multi/db/t_data" "${WORK}/multi/db/t_logic" "${WORK}/multi/db/t_app"
fixture_render v1 t_data,t_logic,t_app "${WORK}/multi"
assert_eq "render with three schemas exits 0" "0" "$?"
[[ -d "${WORK}/multi/db/t_data/tables" && -d "${WORK}/multi/db/t_logic/sources" && -d "${WORK}/multi/db/t_app/views" ]] \
  && pass "data, logic and app go into their own schema folders" \
  || fail "data, logic and app go into their own schema folders" "$(cd "${WORK}/multi" && find db -type d)"

mkdir -p "${WORK}/single/db/t_one"
fixture_render v1 t_one "${WORK}/single"
[[ -d "${WORK}/single/db/t_one/tables" && -d "${WORK}/single/db/t_one/sources" && -d "${WORK}/single/db/t_one/views" ]] \
  && pass "with one schema every part goes into its folder" \
  || fail "with one schema every part goes into its folder" "$(cd "${WORK}/single" && find db -type d)"

mkdir -p "${WORK}/missing/db/t_data"
out="$(fixture_render v1 t_data,t_logic,t_app "${WORK}/missing" 2>&1)"
assert_eq "a schema folder the project lacks is an error" "1" "$?"
[[ "${out}" == *"db/t_logic"* ]] && pass "the error names the missing folder" || fail "the error names the missing folder" "${out}"

#########################################
echo
echo "${passes} passed, ${failures} failed"
[[ ${failures} -eq 0 ]]
