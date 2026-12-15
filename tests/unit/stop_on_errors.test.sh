#!/usr/bin/env bash
# Unit tests for "a deployment stops on errors, not on compile errors"
# (issue #73, docs/adr/0004-stop-on-errors-not-on-compile-errors.md).
# No database needed: apply.sh runs against a stub sqlplus (SQLNET) or a
# stub curl (REST) in a throwaway project.
#
#   bash tests/unit/stop_on_errors.test.sh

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

assert_contains() {
  local name=$1 needle=$2 haystack=$3
  if [[ "${haystack}" == *"${needle}"* ]]; then pass "${name}"; else fail "${name}" "'${needle}' not found in: ${haystack}"; fi
}

assert_not_contains() {
  local name=$1 needle=$2 haystack=$3
  if [[ "${haystack}" != *"${needle}"* ]]; then pass "${name}"; else fail "${name}" "'${needle}' unexpectedly found in: ${haystack}"; fi
}

STUB_BIN="${WORK}/bin"
mkdir -p "${STUB_BIN}"

# Stub sqlplus. Answers the connection check and the proxy preflight. Every
# other script (a file given as @file, or a block on stdin) is logged as
# "RUN <script> ARGS <args>" to STUB_LOG and "runs" like SQL*Plus: when its
# text or the name of a file it includes with @/@@ matches STUB_SQL_FAIL, a
# SQL error is raised. SQL*Plus then only exits non-zero if the script set
# WHENEVER SQLERROR EXIT: with SQL.SQLCODE the exit code is the ORA number
# modulo 256 (STUB_SQLCODE, default 942 -> 174), otherwise FAILURE (1).
cat > "${STUB_BIN}/sqlplus" <<'STUB'
#!/usr/bin/env bash
script=""
args=()
for a in "$@"; do
  if [[ -n "${script}" ]]; then args+=("${a}"); fi
  if [[ "${a}" == @* && -z "${script}" ]]; then script="${a#@}"; fi
done
if [[ -z "${script}" ]]; then
  text="$(cat)"
  if [[ "${text}" == *"connected to schema"* ]]; then
    echo "connected to schema STUB"
    exit 0
  fi
  if [[ "${text}" == *user_proxies* ]]; then
    echo "DBFLOW_PROXY_COUNT:0"
    exit 0
  fi
  echo "RUN <block> $(echo "${text}" | grep -E '^@' | tr '\n' ' ')" >> "${STUB_LOG}"
else
  text="$(cat "${script}")"
  echo "RUN ${script} ARGS ${args[*]}" >> "${STUB_LOG}"
fi
if [[ -n "${STUB_SQL_FAIL:-}" && ( "${script}" == *"${STUB_SQL_FAIL}"* || "${text}" == *"${STUB_SQL_FAIL}"* ) ]]; then
  echo "ORA-$(printf '%05d' "${STUB_SQLCODE:-942}"): stub error"
  lower="$(echo "${text}" | tr '[:upper:]' '[:lower:]')"
  if [[ "${lower}" == *"whenever sqlerror exit sql.sqlcode"* ]]; then
    exit $(( ${STUB_SQLCODE:-942} % 256 ))
  elif [[ "${lower}" == *"whenever sqlerror exit"* ]]; then
    exit 1
  fi
fi
exit 0
STUB
chmod +x "${STUB_BIN}/sqlplus"

# Stub curl for the rest_compile endpoints. GET /compile (connection check)
# answers success:true. A POST to /compile logs "POST <file_name>" and
# answers STUB_REST_RESPONSE when file_name matches STUB_REST_MATCH, else
# success:true.
cat > "${STUB_BIN}/curl" <<'STUB'
#!/usr/bin/env bash
method=GET file_name="" prev=""
for a in "$@"; do
  [[ "${prev}" == "-X" ]] && method="${a}"
  [[ "${prev}" == "--header" && "${a}" == file_name:* ]] && file_name="${a#file_name:}"
  prev="${a}"
done
url="${*: -1}"
if [[ "${method}" == GET ]]; then
  echo '{"success":true}'
  exit 0
fi
echo "POST ${url##*/} ${file_name}" >> "${STUB_LOG}"
if [[ -n "${STUB_REST_MATCH:-}" && "${file_name}" == *"${STUB_REST_MATCH}"* ]]; then
  echo "${STUB_REST_RESPONSE}"
else
  echo '{"success":true,"log_results":[]}'
fi
exit 0
STUB
chmod +x "${STUB_BIN}/curl"

# Creates a SINGLE project with folder db/app and an init artifact 1.0.0 in
# the depot whose install file calls one file per argument ($3..).
make_project() {
  local dir=$1 conn_mode=$2
  shift 2
  rm -rf "${dir}"
  mkdir -p "${dir}/_depot/develop" "${dir}/stage/db/app/tables"
  ln -s "${DBFLOW_DIR}" "${dir}/.dbFlow"
  cat > "${dir}/build.env" <<ENV
PROJECT=demo
PROJECT_MODE=SINGLE
APP_SCHEMA=app
ENV
  cat > "${dir}/apply.env" <<ENV
DB_APP_USER=APP_DEV
DB_APP_PWD="!$(echo secret | base64)"
DB_TNS=db:1521/pdb
CONN_MODE=${conn_mode}
REST_SQL_URL=http://stub/ords/app/dbflow
REST_USES_OAUTH=FALSE
REST_APP_SCHEMA=APP_DEV
REST_WORKSPACE=DEMO
DEPOT_PATH=_depot
STAGE=develop
LOG_PATH=_logs
CLEAR_SCHEMA_ON_INIT=YES
ENV
  local install="${dir}/stage/db/app/init_app_1.0.0.sql"
  # the error handling build.sh writes at the top of every install file
  grep -m1 -o 'WHENEVER SQLERROR EXIT [A-Z.]*' "${DBFLOW_DIR}/build.sh" > "${install}"
  local f
  for f in "$@"; do
    echo "create table ${f} (id number);" > "${dir}/stage/db/app/tables/${f}.sql"
    echo "@@tables/${f}.sql" >> "${install}"
  done
  (cd "${dir}/stage" && tar -czf "${dir}/_depot/develop/init_1.0.0.tar.gz" db)
  rm -rf "${dir}/stage"
}

# Runs apply.sh --init 1.0.0 in project $1; prints "<exit code>|<output>".
run_apply() {
  local dir=$1
  local out rc
  : > "${WORK}/stub.log"
  out="$(cd "${dir}" && PATH="${STUB_BIN}:${PATH}" STUB_LOG="${WORK}/stub.log" DBFLOW_JENKINS=1 \
    ./.dbFlow/apply.sh --init --version 1.0.0 2>&1 < /dev/null)"
  rc=$?
  echo "${rc}|${out}"
}

#########################################
# Schema clearing (SQLNET)
#########################################

project="${WORK}/clear_fails"
make_project "${project}" SQLNET t1
result="$(STUB_SQL_FAIL=drop_all.sql run_apply "${project}")"
assert_eq "SQLNET: a failing drop_all aborts the init deployment with exit 1" "1" "${result%%|*}"
assert_not_contains "SQLNET: a failing drop_all runs no install file" "init_app_1.0.0.sql" "$(cat "${WORK}/stub.log")"
assert_not_contains "SQLNET: a failing drop_all is not logged as dropped" "DROPPED ALL OBJECTS" "${result}"
assert_contains "SQLNET: a failing drop_all records the deployment as failure" "failure" "$(cat "${project}/version.md" 2>/dev/null)"

project="${WORK}/clear_ok"
make_project "${project}" SQLNET t1
result="$(run_apply "${project}")"
assert_eq "SQLNET: a clean drop_all goes on with the deployment" "0" "${result%%|*}"
assert_contains "SQLNET: drop_all is called without positional arguments" "RUN .dbFlow/lib/drop_all.sql ARGS "$'\n' "$(cat "${WORK}/stub.log")"$'\n'

#########################################
# Install files (SQLNET)
#########################################

# ORA-00942 (exit 174), ORA-00001 (exit 1: used to skip the failure handling)
# and ORA-01536 (1536 % 256 = 0: used to look like success).
for sqlcode in 942 1 1536; do
  project="${WORK}/install_fails_${sqlcode}"
  make_project "${project}" SQLNET t1 t2
  result="$(STUB_SQL_FAIL=tables/t1.sql STUB_SQLCODE=${sqlcode} run_apply "${project}")"
  assert_eq "SQLNET: an install file failing with ORA-${sqlcode} aborts the deployment with exit 1" "1" "${result%%|*}"
  assert_contains "SQLNET: an install file failing with ORA-${sqlcode} names the install file" \
    "ERROR when executing db/app/init_app_1.0.0.sql" "${result}"
  assert_contains "SQLNET: an install file failing with ORA-${sqlcode} records the deployment as failure" \
    "failure" "$(cat "${project}/version.md" 2>/dev/null)"
done

echo
echo "${passes} passed, ${failures} failed"
[[ ${failures} -eq 0 ]]
