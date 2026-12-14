#!/usr/bin/env bash
# Unit tests for the SINGLE connection rule and the leftover-proxy preflight
# (issue #63, docs/adr/0007-single-connects-as-db-app-user.md).
# No database needed: sqlplus is replaced by a stub.
#
#   bash tests/unit/single_db_app_user.test.sh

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

# Runs a snippet in a fresh bash that has sourced lib.sh in an empty project dir.
in_lib() {
  local project="${WORK}/lib_project"
  mkdir -p "${project}"
  (cd "${project}" && bash -c "source '${DBFLOW_DIR}/lib.sh'; set +o errexit; $1" 2>&1)
}

connect_string() {
  # $1: env assignments, $2: folder
  in_lib "DB_TNS=db:1521/pdb; DB_APP_PWD=secret; $1; get_connect_string '$2'"
}

#########################################
# get_connect_string
#########################################

assert_eq "SINGLE with a label folder connects as DB_APP_USER" \
  "APP_DEV/secret@db:1521/pdb" \
  "$(connect_string 'PROJECT_MODE=SINGLE; DB_APP_USER=APP_DEV' app)"

assert_eq "SINGLE ignores DBFLOW_<FOLDER>_PWD when DB_APP_USER is set" \
  "APP_DEV/secret@db:1521/pdb" \
  "$(connect_string 'PROJECT_MODE=SINGLE; DB_APP_USER=APP_DEV; DBFLOW_app_PWD=schemapwd' app)"

assert_eq "SINGLE uses the schema password only when DB_APP_USER is empty" \
  "app/schemapwd@db:1521/pdb" \
  "$(connect_string 'PROJECT_MODE=SINGLE; DB_APP_USER=; DBFLOW_app_PWD=schemapwd' app)"

assert_eq "MULTI uses a proxy connection for a schema other than DB_APP_USER" \
  "DEPLOY[app_logic]/secret@db:1521/pdb" \
  "$(connect_string 'PROJECT_MODE=MULTI; DB_APP_USER=DEPLOY' app_logic)"

assert_eq "MULTI still prefers a schema password" \
  "app_logic/schemapwd@db:1521/pdb" \
  "$(connect_string 'PROJECT_MODE=MULTI; DB_APP_USER=DEPLOY; DBFLOW_app_logic_PWD=schemapwd' app_logic)"

assert_eq "FLEX strips the sort prefix and uses a proxy connection" \
  "DEPLOY[hr]/secret@db:1521/pdb" \
  "$(connect_string 'PROJECT_MODE=FLEX; DB_APP_USER=DEPLOY' 10_hr)"

assert_eq "FLEX still prefers a schema password" \
  "hr/schemapwd@db:1521/pdb" \
  "$(connect_string 'PROJECT_MODE=FLEX; DB_APP_USER=DEPLOY; DBFLOW_hr_PWD=schemapwd' 10_hr)"

echo
echo "${passes} passed, ${failures} failed"
[[ ${failures} -eq 0 ]]
