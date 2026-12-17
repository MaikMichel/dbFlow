#!/usr/bin/env bash
# Unit tests for issue #54: apply.sh asks for DB_APP_PWD only when a schema
# being deployed connects with it. A schema with its own DBFLOW_<schema>_PWD
# does not (see get_connect_string). Folders with a number prefix
# (1_myschema) are matched to DBFLOW_myschema_PWD.
# No database needed. Tests that need a terminal run under script(1).
#
#   bash tests/unit/skip_app_pwd_prompt.test.sh

DBFLOW_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT

failures=0
passes=0

pass() { passes=$((passes + 1)); echo "ok   - $1"; }
fail() { failures=$((failures + 1)); echo "FAIL - $1"; if [[ -n "${2:-}" ]]; then echo "       $2"; fi; }

assert_contains() {
  local name=$1 needle=$2 haystack=$3
  if [[ "${haystack}" == *"${needle}"* ]]; then pass "${name}"; else fail "${name}" "expected to find '${needle}' in: ${haystack}"; fi
}

assert_not_contains() {
  local name=$1 needle=$2 haystack=$3
  if [[ "${haystack}" != *"${needle}"* ]]; then pass "${name}"; else fail "${name}" "did not expect '${needle}' in: ${haystack}"; fi
}

# Runs a command with a timeout, so a script waiting for input fails the test
# instead of hanging it. Prints the output, then "rc=<exit code>".
run_bounded() {
  local secs=$1; shift
  local out rc
  out="$( "$@" 2>&1 & pid=$!
          ( sleep "${secs}"; kill -9 "${pid}" ) >/dev/null 2>&1 & watcher=$!
          wait "${pid}"; rc=$?
          kill "${watcher}" 2>/dev/null
          exit "${rc}" )"
  rc=$?
  printf '%s\nrc=%s\n' "${out}" "${rc}"
}

# A FLEX project with the schema folders db/1_hr and db/2_sales.
# load_project_env reads them into DBFOLDERS (the project has no env files).
PROJECT="${WORK}/project"
mkdir -p "${PROJECT}/db/1_hr" "${PROJECT}/db/2_sales" "${PROJECT}/db/_setup"

# Runs a snippet in a fresh bash that has sourced lib.sh and loaded the project,
# errexit on as in apply.sh. stdin is the caller's (CI mode without a terminal).
# $1: env assignments done before lib.sh is sourced, $2: snippet.
in_project() {
  (cd "${PROJECT}" && env -u DBFLOW_JENKINS -u DB_APP_PWD -u DBFLOW_hr_PWD -u DBFLOW_sales_PWD \
     bash -c "$1; source '${DBFLOW_DIR}/lib.sh'; load_project_env; CONN_MODE=SQLNET; $2" 2>&1)
}

# Same, with stdin on a terminal; $3 is typed into it.
in_project_tty() {
  local snippet_file
  snippet_file="$(mktemp "${WORK}/snippet.XXXXXX")"
  printf '%s\n' "unset DBFLOW_JENKINS DB_APP_PWD DBFLOW_hr_PWD DBFLOW_sales_PWD; $1; cd '${PROJECT}' && source '${DBFLOW_DIR}/lib.sh'; load_project_env; CONN_MODE=SQLNET; $2" > "${snippet_file}"
  if [[ "$(uname)" == "Darwin" ]]; then
    { printf '%b' "${3:-}"; sleep 1; } | script -q /dev/null bash "${snippet_file}" 2>&1 | tr -d '\r'
  else
    { printf '%b' "${3:-}"; sleep 1; } | script -qec "bash '${snippet_file}'" /dev/null 2>&1 | tr -d '\r'
  fi
}

FLEX='export PROJECT_MODE=FLEX DB_APP_USER=DEPLOY DB_TNS=db:1521/pdb'
AFTER='read_db_pass; echo "AFTER pwd=${DB_APP_PWD}"'

#########################################
# every schema has DBFLOW_<schema>_PWD
#########################################

out="$(run_bounded 5 in_project "${FLEX}; export DBFLOW_hr_PWD=hrpwd DBFLOW_sales_PWD=salespwd" "${AFTER}" </dev/null)"
assert_contains "no prompt in CI mode when every schema has DBFLOW_<schema>_PWD" "AFTER pwd=" "${out}"
assert_not_contains "CI mode does not stop for DB_APP_PWD when every schema has DBFLOW_<schema>_PWD" "Set DB_APP_PWD" "${out}"
assert_contains "read_db_pass says why DB_APP_PWD is not needed" "DBFLOW_<schema>_PWD" "${out}"

out="$(run_bounded 10 in_project_tty "${FLEX}; export DBFLOW_hr_PWD=hrpwd DBFLOW_sales_PWD=salespwd" "${AFTER}" 'typed\n')"
assert_not_contains "no prompt on a terminal when every schema has DBFLOW_<schema>_PWD" "Enter Password for deployment user" "${out}"
assert_contains "read_db_pass on a terminal goes on without reading a password" "AFTER pwd=" "${out}"
assert_not_contains "read_db_pass on a terminal does not read the typed input" "pwd=typed" "${out}"

#########################################
# a schema lacks DBFLOW_<schema>_PWD
#########################################

out="$(run_bounded 5 in_project "${FLEX}; export DBFLOW_hr_PWD=hrpwd" "${AFTER}" </dev/null)"
assert_contains "CI mode stops for DB_APP_PWD when one schema lacks DBFLOW_<schema>_PWD" "Set DB_APP_PWD" "${out}"
assert_not_contains "CI mode with one schema lacking a password does not go on" "AFTER" "${out}"

out="$(run_bounded 10 in_project_tty "${FLEX}; export DBFLOW_hr_PWD=hrpwd" "${AFTER}" 'typed\n')"
assert_contains "terminal prompts for DB_APP_PWD when one schema lacks DBFLOW_<schema>_PWD" "Enter Password for deployment user DEPLOY" "${out}"
assert_contains "terminal takes the typed DB_APP_PWD" "AFTER pwd=typed" "${out}"

out="$(run_bounded 5 in_project "${FLEX}" "${AFTER}" </dev/null)"
assert_contains "CI mode stops for DB_APP_PWD when no schema has a password" "Set DB_APP_PWD" "${out}"

out="$(run_bounded 5 in_project "${FLEX}; export DB_APP_PWD=apppwd" "${AFTER}" </dev/null)"
assert_contains "a given DB_APP_PWD is kept without asking" "AFTER pwd=apppwd" "${out}"

#########################################
# the number prefix of a folder
#########################################

# DBFLOW_1_hr_PWD is not the password of folder 1_hr: the schema is hr.
out="$(run_bounded 5 in_project "${FLEX}; export DBFLOW_1_hr_PWD=hrpwd DBFLOW_2_sales_PWD=salespwd" "${AFTER}" </dev/null)"
assert_contains "the folder name with its number prefix is not matched" "Set DB_APP_PWD" "${out}"

out="$(run_bounded 5 in_project "${FLEX}; export DBFLOW_hr_PWD=hrpwd DBFLOW_sales_PWD=salespwd" 'echo "folders=${DBFOLDERS[*]}"; '"${AFTER}" </dev/null)"
assert_contains "the project folders carry a number prefix" "folders=1_hr 2_sales" "${out}"
assert_contains "folder 1_hr is matched to DBFLOW_hr_PWD" "AFTER pwd=" "${out}"

#########################################
# FLEX: APEX and REST schemas outside db/
#########################################

# apply.sh connects to apex/<connection>/<workspace>/<app> as <connection>
# and to rest/<schema> as <schema>, also when they have no db/ folder.
DB_ONLY_PROJECT="${PROJECT}"
PROJECT="${WORK}/flex_apex_rest"
mkdir -p "${PROJECT}/db/1_hr" "${PROJECT}/apex/3_shop/SHOP_WS/f100" "${PROJECT}/rest/billing/modules"

out="$(run_bounded 5 in_project "${FLEX}; export DBFLOW_hr_PWD=hrpwd DBFLOW_billing_PWD=billpwd" "${AFTER}" </dev/null)"
assert_contains "CI mode stops for DB_APP_PWD when an APEX connection lacks DBFLOW_<schema>_PWD" "Set DB_APP_PWD" "${out}"

out="$(run_bounded 5 in_project "${FLEX}; export DBFLOW_hr_PWD=hrpwd DBFLOW_shop_PWD=shoppwd" "${AFTER}" </dev/null)"
assert_contains "CI mode stops for DB_APP_PWD when a REST schema lacks DBFLOW_<schema>_PWD" "Set DB_APP_PWD" "${out}"

out="$(run_bounded 5 in_project "${FLEX}; export DBFLOW_hr_PWD=hrpwd DBFLOW_shop_PWD=shoppwd DBFLOW_billing_PWD=billpwd" "${AFTER}" </dev/null)"
assert_contains "no prompt when db, APEX and REST schemas all have DBFLOW_<schema>_PWD" "AFTER pwd=" "${out}"
assert_not_contains "CI mode does not stop when db, APEX and REST schemas all have a password" "Set DB_APP_PWD" "${out}"

PROJECT="${DB_ONLY_PROJECT}"

#########################################
# SINGLE connects as DB_APP_USER (docs/adr/0007)
#########################################

PROJECT="${WORK}/single"
mkdir -p "${PROJECT}/db/hr"
SINGLE='export PROJECT_MODE=SINGLE APP_SCHEMA=hr DATA_SCHEMA=hr LOGIC_SCHEMA=hr DB_TNS=db:1521/pdb'

out="$(run_bounded 5 in_project "${SINGLE} DB_APP_USER=APP_DEV DBFLOW_hr_PWD=hrpwd" "${AFTER}" </dev/null)"
assert_contains "SINGLE with DB_APP_USER still needs DB_APP_PWD, schema password or not" "Set DB_APP_PWD" "${out}"

out="$(run_bounded 5 in_project "${SINGLE} DB_APP_USER= DBFLOW_hr_PWD=hrpwd" "${AFTER}" </dev/null)"
assert_contains "SINGLE without DB_APP_USER uses the schema password and does not ask" "AFTER pwd=" "${out}"

PROJECT="${DB_ONLY_PROJECT}"

#########################################
# configured schemas outside db/
#########################################

ALL_PWDS='DBFLOW_hr_PWD=hrpwd DBFLOW_sales_PWD=salespwd'

# REST_APP_SCHEMA is only used with CONN_MODE=REST, never for a SQLNET login.
out="$(run_bounded 5 in_project "${FLEX}; export ${ALL_PWDS} REST_APP_SCHEMA=restapp" "${AFTER}" </dev/null)"
assert_contains "REST_APP_SCHEMA without DBFLOW_<schema>_PWD does not force a prompt" "AFTER pwd=" "${out}"
assert_not_contains "CI mode does not stop for REST_APP_SCHEMA" "Set DB_APP_PWD" "${out}"

# APP_SCHEMA, CHANGELOG_SCHEMA and RELEASENOTES_SCHEMA are connected to over
# SQLNET, also when they have no db/ folder.
for var in APP_SCHEMA CHANGELOG_SCHEMA RELEASENOTES_SCHEMA; do
  out="$(run_bounded 5 in_project "${FLEX}; export ${ALL_PWDS} ${var}=extern" "${AFTER}" </dev/null)"
  assert_contains "CI mode stops for DB_APP_PWD when ${var} lacks DBFLOW_<schema>_PWD" "Set DB_APP_PWD" "${out}"

  out="$(run_bounded 10 in_project_tty "${FLEX}; export ${ALL_PWDS} ${var}=extern" "${AFTER}" 'typed\n')"
  assert_contains "terminal prompts for DB_APP_PWD when ${var} lacks DBFLOW_<schema>_PWD" "Enter Password for deployment user DEPLOY" "${out}"

  out="$(run_bounded 5 in_project "${FLEX}; export ${ALL_PWDS} ${var}=extern DBFLOW_extern_PWD=extpwd" "${AFTER}" </dev/null)"
  assert_contains "no prompt when ${var} has DBFLOW_<schema>_PWD" "AFTER pwd=" "${out}"
done

#########################################
# MULTI: hooks run in every db/ schema
#########################################

# In MULTI, DBFOLDERS is DATA/LOGIC/APP, but a hook file runs in any schema
# under db/ whose name it contains (get_schema_from_file_name, DBSCHEMAS).
PROJECT="${WORK}/multi_extra"
mkdir -p "${PROJECT}/db/data" "${PROJECT}/db/logic" "${PROJECT}/db/app" "${PROJECT}/db/extra"
MULTI='export PROJECT_MODE=MULTI DB_APP_USER=DEPLOY DB_TNS=db:1521/pdb DATA_SCHEMA=data LOGIC_SCHEMA=logic APP_SCHEMA=app DBFLOW_data_PWD=d DBFLOW_logic_PWD=l DBFLOW_app_PWD=a'

out="$(run_bounded 5 in_project "${MULTI}" "${AFTER}" </dev/null)"
assert_contains "MULTI: CI mode stops for DB_APP_PWD when an extra db folder lacks DBFLOW_<schema>_PWD" "Set DB_APP_PWD" "${out}"

out="$(run_bounded 10 in_project_tty "${MULTI}" "${AFTER}" 'typed\n')"
assert_contains "MULTI: terminal prompts when an extra db folder lacks DBFLOW_<schema>_PWD" "Enter Password for deployment user DEPLOY" "${out}"

out="$(run_bounded 5 in_project "${MULTI} DBFLOW_extra_PWD=e" "${AFTER}" </dev/null)"
assert_contains "MULTI: no prompt when the extra db folder has DBFLOW_<schema>_PWD too" "AFTER pwd=" "${out}"
assert_not_contains "MULTI: CI mode does not stop when every db folder has a password" "Set DB_APP_PWD" "${out}"

PROJECT="${DB_ONLY_PROJECT}"

#########################################
# CONN_MODE=REST never asks
#########################################

out="$(run_bounded 5 in_project "${FLEX}" 'CONN_MODE=REST; '"${AFTER}" </dev/null)"
assert_contains "CONN_MODE=REST does not ask for DB_APP_PWD" "AFTER pwd=" "${out}"

#########################################
echo
echo "${passes} passed, ${failures} failed"
[[ ${failures} -eq 0 ]]
