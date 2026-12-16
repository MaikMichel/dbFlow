#!/usr/bin/env bash
# Unit tests for the file-end marker in REST payloads (issue #102, follow-up
# to #91): `expand_rest_sql_file` in apply.sh writes one marker line after the
# text of every SQL file it expands, the master file and each @/@@ include,
# so rest_compile can end each file on its own, as SQL*Plus does. The marker
# names the file relative to the project root.
# No database needed: the REST expansion functions are taken from apply.sh.
#
#   bash tests/unit/rest_file_end_marker.test.sh

DBFLOW_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT

failures=0
passes=0

pass() { passes=$((passes + 1)); echo "ok   - $1"; }
fail() { failures=$((failures + 1)); echo "FAIL - $1"; if [[ -n "${2:-}" ]]; then echo "       $2"; fi; }

assert_eq() {
  local name=$1 expected=$2 actual=$3
  if [[ "${expected}" == "${actual}" ]]; then pass "${name}"; else fail "${name}" "expected '${expected}', got '${actual}'"; fi
}

# apply.sh runs a deployment when sourced, so only the REST expansion
# functions are loaded; timelog is stubbed. Every top-level function between
# the REST_FILE_END_MARKER assignment and run_sql_file_rest is taken, so a new
# helper there comes along; the check below fails loudly when one we call is
# missing (renamed or moved).
FUNCS="${WORK}/rest_expand_functions.sh"
awk '/^function reset_rest_defines\(\)/ { on = 1 }
     /^function run_sql_file_rest\(\)/ { on = 0 }
     on || /^REST_FILE_END_MARKER=/' \
  "${DBFLOW_DIR}/apply.sh" > "${FUNCS}"

missing="$(
  # shellcheck source=/dev/null
  source "${FUNCS}" 2>&1 >/dev/null
  for f in reset_rest_defines register_rest_define substitute_rest_defines expand_rest_sql_file; do
    declare -F "${f}" >/dev/null || echo "${f}"
  done
  [[ -n "${REST_FILE_END_MARKER:-}" ]] || echo "REST_FILE_END_MARKER"
)"
if [[ -n "${missing}" ]]; then
  echo "FAIL - could not load from apply.sh: ${missing//$'\n'/ }"
  exit 1
fi

# Expands file $2 in project root $1 and prints the payload.
expand() {
  local root=$1 file=$2
  (
    cd "${root}" || exit 1
    timelog() { echo "TIMELOG $*" >&2; }
    # shellcheck source=/dev/null
    source "${FUNCS}"
    basepath="$(pwd)"  # logical, as in apply.sh
    target="${WORK}/payload.sql"
    : > "${target}"
    reset_rest_defines
    expand_rest_sql_file "${file}" "$(dirname "${file}")" "${target}" || exit 1
    cat "${target}"
  )
}

# The project is reached through a symlink, so the logical project root
# (basepath, from pwd) differs from the resolved path of each file.
mkdir -p "${WORK}/real/project/db/app/tables" "${WORK}/real/project/db/app/views"
ln -s "${WORK}/real/project" "${WORK}/project"
project="${WORK}/project"

printf '%s\n' "create table t1 (id number)" > "${project}/db/app/tables/t1.sql"
printf '%s\n' "create view v1 as select 1 x from dual;" > "${project}/db/app/views/v1.sql"
printf '%s\n' "prompt master" "@@tables/t1.sql" "@@views/v1.sql" "select 1 from dual;" > "${project}/db/app/master.sql"

expected="$(printf '%s\n' \
  "prompt master" \
  "create table t1 (id number)" \
  "-- dbflow:end-of-file db/app/tables/t1.sql" \
  "create view v1 as select 1 x from dual;" \
  "-- dbflow:end-of-file db/app/views/v1.sql" \
  "select 1 from dual;" \
  "-- dbflow:end-of-file db/app/master.sql")"

assert_eq "each expanded file ends with a file-end marker naming it relative to the project root" \
  "${expected}" "$(expand "${project}" db/app/master.sql)"

# a file whose last line has no line break: that line is kept, the marker
# still goes on a line of its own
printf '%s' "/" > "${project}/db/app/tables/t2.sql"
printf '%s\n' "begin null; end;" "@@tables/t2.sql" > "${project}/db/app/master2.sql"

expected="$(printf '%s\n' \
  "begin null; end;" \
  "/" \
  "-- dbflow:end-of-file db/app/tables/t2.sql" \
  "-- dbflow:end-of-file db/app/master2.sql")"

assert_eq "the last line of a file without a final line break is kept before the marker" \
  "${expected}" "$(expand "${project}" db/app/master2.sql)"

echo
echo "${passes} passed, ${failures} failed"
[[ ${failures} -eq 0 ]]
