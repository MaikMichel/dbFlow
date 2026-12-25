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
# SQL error is raised (text and STUB_SQL_FAIL are compared with every run of
# whitespace squeezed to one blank, so markers don't depend on alignment).
# SQL*Plus then only exits non-zero if the script set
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
squeeze() { printf '%s' "$1" | tr -s '[:space:]' ' '; }
if [[ -n "${STUB_SQL_FAIL:-}" && ( "${script}" == *"${STUB_SQL_FAIL}"* ||
      "$(squeeze "${text}")" == *"$(squeeze "${STUB_SQL_FAIL}")"* ) ]]; then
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
# answers success:true with api_level 4, the minimum of apply.sh (#59). A POST to /compile logs "POST <file_name>" and
# answers STUB_REST_RESPONSE when file_name matches STUB_REST_MATCH, else
# success:true. It also answers STUB_REST_RESPONSE when the SQL in the
# uploaded ZIP contains STUB_REST_CONTENT_MATCH (whitespace squeezed on both
# sides, as in the sqlplus stub). A POST to /impapp logs
# "POST impapp", then "IMPAPP HEADER <header>" per request header, and
# answers STUB_IMPAPP_RESPONSE (default success:true).
cat > "${STUB_BIN}/curl" <<'STUB'
#!/usr/bin/env bash
method=GET file_name="" payload="" prev=""
ok_response='{"success":true}'
headers=()
for a in "$@"; do
  [[ "${prev}" == "-X" ]] && method="${a}"
  [[ "${prev}" == "--header" ]] && headers+=("${a}")
  [[ "${prev}" == "--header" && "${a}" == file-name:* ]] && file_name="${a#file-name:}"
  [[ "${prev}" == "--data-binary" ]] && payload="${a#@}"
  prev="${a}"
done
url="${*: -1}"
if [[ "${method}" == GET ]]; then
  echo '{"success":true,"version":"4.0.0","api_level":4}'
  exit 0
fi
echo "POST ${url##*/} ${file_name}" >> "${STUB_LOG}"
if [[ "${url}" == */impapp ]]; then
  for h in "${headers[@]}"; do echo "IMPAPP HEADER ${h}" >> "${STUB_LOG}"; done
  echo "${STUB_IMPAPP_RESPONSE:-${ok_response}}"
  exit 0
fi
content=""
if [[ -n "${STUB_REST_CONTENT_MATCH:-}" && -f "${payload}" ]]; then
  content="$(unzip -p "${payload}" 2>/dev/null | tr -s '[:space:]' ' ')"
fi
content_match="$(printf '%s' "${STUB_REST_CONTENT_MATCH:-}" | tr -s '[:space:]' ' ')"
if [[ -n "${STUB_REST_MATCH:-}" && "${file_name}" == *"${STUB_REST_MATCH}"* ]] ||
   [[ -n "${STUB_REST_CONTENT_MATCH:-}" && "${content}" == *"${content_match}"* ]]; then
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
# the stub speaks http:// (#134)
REST_ALLOW_HTTP=TRUE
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
  if [[ -n "${WITH_HOOKS:-}" ]]; then
    mkdir -p "${dir}/stage/.hooks/pre"
    for f in ${WITH_HOOKS}; do
      echo "select 1 from dual;" > "${dir}/stage/.hooks/pre/${f}.sql"
    done
  fi
  if [[ -n "${WITH_APP:-}" ]]; then
    mkdir -p "${dir}/stage/apex/f1000/application"
    echo "apex/f1000" > "${dir}/stage/apex_files_1.0.0.lst"
    echo "@@application/set_environment.sql" > "${dir}/stage/apex/f1000/install.sql"
    echo "p_default_application_id=>1000" > "${dir}/stage/apex/f1000/application/set_environment.sql"
  fi
  # an app that is not part of this deployment: it is set unavailable at the
  # start and available again at the end
  if [[ -n "${WITH_UNDEPLOYED_APP:-}" ]]; then
    mkdir -p "${dir}/stage/apex/f2000"
    echo "-- not deployed" > "${dir}/stage/apex/f2000/README"
    touch "${dir}/stage/apex_files_1.0.0.lst"
  fi
  if [[ -n "${WITH_REST_MODULE:-}" ]]; then
    mkdir -p "${dir}/stage/rest/modules/m1"
    echo "-- module m1" > "${dir}/stage/rest/modules/m1/m1.module.sql"
  fi
  (cd "${dir}/stage" && tar -czf "${dir}/_depot/develop/init_1.0.0.tar.gz" .)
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

project="${WORK}/hook_fails"
WITH_HOOKS="10_app_fails 20_app_ok" make_project "${project}" SQLNET t1
result="$(STUB_SQL_FAIL=10_app_fails run_apply "${project}")"
assert_eq "SQLNET: a failing global hook aborts the deployment with exit 1" "1" "${result%%|*}"
assert_not_contains "SQLNET: a failing global hook runs no install file" "init_app_1.0.0.sql" "$(cat "${WORK}/stub.log")"
assert_contains "SQLNET: a failing global hook names the hook file" "ERROR when executing .hooks/pre/10_app_fails.sql" "${result}"
assert_contains "SQLNET: a failing global hook records the deployment as failure" \
  "failure" "$(cat "${project}/version.md" 2>/dev/null)"

#########################################
# REST mode
#########################################

# Response shapes of rest_compile.pkb: build_error_response for a real error,
# and success:true with a WARNING entry (ORA-24344) for a compile problem.
REST_ERROR_RESPONSE='{"success":false,"error":true,"code":-942,"message":"ORA-00942: table or view does not exist",
"log_results":[{"statement_type":"CREATE","status":"ERROR","error_message":"ORA-00942: table or view does not exist","user_errors":[]}]}'
REST_WARNING_RESPONSE='{"success":true,"info":{"total_statements":2,"executed_count":2,"warning_count":1},
"log_results":[{"statement_type":"CREATE","status":"WARNING","error_message":"ORA-24344: success with compilation error",
"user_errors":[{"attribute":"ERROR","typeid":"ORA-00942","fileinfo":"db/app/views/v1.sql:3:8","errtext":"table or view does not exist"}]},
{"statement_type":"GRANT","status":"SUCCESS","error_message":null}]}'
REST_WARNING_NO_DETAILS='{"success":true,"info":{"warning_count":1},
"log_results":[{"statement_type":"CREATE","status":"WARNING","error_message":"ORA-24344: success with compilation error","user_errors":[]}]}'

project="${WORK}/rest_install_fails"
make_project "${project}" REST t1 t2
result="$(STUB_REST_MATCH=tables/t1.sql STUB_REST_RESPONSE="${REST_ERROR_RESPONSE}" run_apply "${project}")"
assert_eq "REST: success:false from /compile aborts the deployment with exit 1" "1" "${result%%|*}"
assert_not_contains "REST: success:false from /compile runs no further file" "tables/t2.sql" "$(cat "${WORK}/stub.log")"
assert_contains "REST: success:false from /compile prints the error" "ORA-00942: table or view does not exist" "${result}"
assert_contains "REST: success:false from /compile records the deployment as failure" \
  "failure" "$(cat "${project}/version.md" 2>/dev/null)"
assert_eq "REST: success:false from /compile logs exactly one failure line" \
  "1" "$(grep -c -E 'ERROR when executing|REST execution of .* failed' <<< "${result}")"

project="${WORK}/rest_clear_fails"
make_project "${project}" REST t1
result="$(STUB_REST_MATCH=drop_all.sql STUB_REST_RESPONSE="${REST_ERROR_RESPONSE}" run_apply "${project}")"
assert_eq "REST: a failing drop_all aborts the init deployment with exit 1" "1" "${result%%|*}"
assert_not_contains "REST: a failing drop_all runs no install file" "tables/t1.sql" "$(cat "${WORK}/stub.log")"
assert_contains "REST: a failing drop_all records the deployment as failure" \
  "failure" "$(cat "${project}/version.md" 2>/dev/null)"

project="${WORK}/rest_compile_warning"
make_project "${project}" REST t1 t2
result="$(STUB_REST_MATCH=tables/t1.sql STUB_REST_RESPONSE="${REST_WARNING_RESPONSE}" run_apply "${project}")"
assert_eq "REST: a compile problem with success:true lets the deployment go on" "0" "${result%%|*}"
assert_contains "REST: a compile problem with success:true still runs the next file" "tables/t2.sql" "$(cat "${WORK}/stub.log")"
assert_contains "REST: a compile problem with success:true prints the problem line" "db/app/views/v1.sql:3:8" "${result}"
assert_contains "REST: a compile problem with success:true prints the error text" "table or view does not exist" "${result}"

project="${WORK}/rest_compile_warning_no_details"
make_project "${project}" REST t1
result="$(STUB_REST_MATCH=tables/t1.sql STUB_REST_RESPONSE="${REST_WARNING_NO_DETAILS}" run_apply "${project}")"
assert_eq "REST: a warning without user_errors lets the deployment go on" "0" "${result%%|*}"
assert_contains "REST: a warning without user_errors prints the statement's message" "ORA-24344" "${result}"

# A statement left open at the end of a file (issue #91): a WARNING with
# success:true that is no compile problem, so it has no ORA-24344 label.
REST_WARNING_INCOMPLETE='{"success":true,"info":{"total_statements":1,"executed_count":0,"warning_count":1},
"log_results":[{"statement_type":"INCOMPLETE","status":"WARNING","error_message":"Statement at the end of tables/t1.sql is not terminated (no \";\" or \"/\" line) and was not run"}]}'

project="${WORK}/rest_warning_incomplete"
make_project "${project}" REST t1 t2
result="$(STUB_REST_MATCH=tables/t1.sql STUB_REST_RESPONSE="${REST_WARNING_INCOMPLETE}" run_apply "${project}")"
assert_eq "REST: an unterminated statement warning lets the deployment go on" "0" "${result%%|*}"
assert_contains "REST: an unterminated statement warning prints its message" "is not terminated" "${result}"
assert_not_contains "REST: an unterminated statement warning has no ORA-24344 label" "ORA-24344" "${result}"
assert_not_contains "REST: an unterminated statement warning prints its message on the line after WARNING and the file" \
  "WARNING" "$(grep -a 'is not terminated' <<< "${result}")"
assert_contains "REST: an unterminated statement warning without file_name names the file sent (older rest_compile)" \
  "db/app/tables/t1.sql:1:1" "$(grep -a -B1 'is not terminated' <<< "${result}")"

# Issue #102: the statement was left open in a file pulled in with @/@@;
# rest_compile names that file in the entry's file_name, and the problem line
# points to it instead of to the file sent.
REST_WARNING_INCOMPLETE_INCLUDED='{"success":true,"info":{"total_statements":1,"executed_count":0,"warning_count":1},
"log_results":[{"statement_type":"INCOMPLETE","status":"WARNING","file_name":"db/app/tables/t1_part.sql","error_message":"Statement at the end of db/app/tables/t1_part.sql is not terminated (no \";\" or \"/\" line) and was not run"}]}'

project="${WORK}/rest_warning_incomplete_included"
make_project "${project}" REST t1 t2
result="$(STUB_REST_MATCH=tables/t1.sql STUB_REST_RESPONSE="${REST_WARNING_INCOMPLETE_INCLUDED}" run_apply "${project}")"
assert_eq "REST: an unterminated statement in an included file lets the deployment go on" "0" "${result%%|*}"
assert_contains "REST: an unterminated statement in an included file names the included file in the problem line" \
  "db/app/tables/t1_part.sql:1:1" "$(grep -a -B1 'is not terminated' <<< "${result}")"
assert_not_contains "REST: an unterminated statement in an included file does not name the file sent" \
  "db/app/tables/t1.sql:1:1" "$(grep -a -B1 'is not terminated' <<< "${result}")"

# Issue #103: an anonymous block without "/" took in the code after its
# END;. rest_compile does not run it and answers with an error
# (build_error_response, success:false) whose log entry names the included
# file the block is in (file_name) when it is known. Ended by a later "/"
# line, the buffer ran and failed to parse (PLS-00103); the error names the
# lines taken in, and the file sent.
REST_ERROR_BLOCK_OVERRUN_INCLUDED='{"success":false,"error":true,"code":-20103,"message":"ORA-20103: Anonymous block in db/app/tables/t1_part.sql has no \"/\" line after its END; and took in the lines after it up to the end of the file, so it was not run. Add a \"/\" line after the block. Lines taken in: insert into t1 values (1);",
"log_results":[{"statement_type":"BLOCK_OVERRUN","status":"ERROR","error_message":"Anonymous block in db/app/tables/t1_part.sql has no \"/\" line after its END; and took in the lines after it up to the end of the file, so it was not run. Add a \"/\" line after the block. Lines taken in: insert into t1 values (1);","duration_ms":0,"file_name":"db/app/tables/t1_part.sql","statement_preview":["begin","  null;","end;"]}]}'
REST_ERROR_BLOCK_OVERRUN='{"success":false,"error":true,"code":-6550,"message":"ORA-06550: line 4, column 1:\nPLS-00103: Encountered the symbol \"INSERT\"",
"log_results":[{"statement_type":"BLOCK_OVERRUN","status":"ERROR","error_message":"Anonymous block in db/app/tables/t1.sql has no \"/\" line after its END; and took in the lines after it up to the next \"/\" line, which ran them as one block. Add a \"/\" line after the block. Lines taken in: insert into t1 values (1); - ORA-06550: line 4, column 1:\nPLS-00103: Encountered the symbol \"INSERT\"","duration_ms":0,"user_errors":[],"statement_preview":["begin","  null;","end;","insert into t1 values (1);"]}]}'

project="${WORK}/rest_block_overrun_included"
make_project "${project}" REST t1 t2
result="$(STUB_REST_MATCH=tables/t1.sql STUB_REST_RESPONSE="${REST_ERROR_BLOCK_OVERRUN_INCLUDED}" run_apply "${project}")"
assert_eq "REST: a block that took in later code aborts the deployment with exit 1" "1" "${result%%|*}"
assert_not_contains "REST: a block that took in later code runs no further file" "tables/t2.sql" "$(cat "${WORK}/stub.log")"
assert_contains "REST: a block that took in later code prints the lines it took in" \
  "Lines taken in: insert into t1 values (1);" "${result}"
assert_contains "REST: a block that took in later code is printed as an ERROR" \
  "ERROR" "$(grep -a -B1 'Lines taken in' <<< "${result}" | head -1)"
assert_contains "REST: a block that took in later code in an included file names that file in the problem line" \
  "db/app/tables/t1_part.sql:1:1" "$(grep -a -B1 'Lines taken in' <<< "${result}")"
assert_not_contains "REST: a block that took in later code in an included file does not name the file sent" \
  "db/app/tables/t1.sql:1:1" "$(grep -a -B1 'Lines taken in' <<< "${result}")"
assert_contains "REST: a block that took in later code records the deployment as failure" \
  "failure" "$(cat "${project}/version.md" 2>/dev/null)"

project="${WORK}/rest_block_overrun"
make_project "${project}" REST t1
result="$(STUB_REST_MATCH=tables/t1.sql STUB_REST_RESPONSE="${REST_ERROR_BLOCK_OVERRUN}" run_apply "${project}")"
assert_eq "REST: a block that took in later code up to a slash line aborts the deployment with exit 1" "1" "${result%%|*}"
assert_contains "REST: a block that took in later code without file_name names the file sent" \
  "db/app/tables/t1.sql:1:1" "$(grep -a -B1 'Lines taken in' <<< "${result}")"

# A WARNING entry (a statement left open at the end of an included file)
# must not hide a BLOCK_OVERRUN ERROR in the same response: both are
# printed, the ERROR once, with its file_name.
REST_ERROR_BLOCK_OVERRUN_WITH_WARNING='{"success":false,"error":true,"code":-20103,"message":"ORA-20103: Anonymous block in db/app/tables/t1_b.sql has no \"/\" line after its END; and took in the lines after it up to the end of the file, so it was not run. Add a \"/\" line after the block. Lines taken in: insert into t1 values (1);",
"log_results":[{"statement_type":"INCOMPLETE","status":"WARNING","file_name":"db/app/tables/t1_a.sql","error_message":"Statement at the end of db/app/tables/t1_a.sql is not terminated (no \";\" or \"/\" line) and was not run"},
{"statement_type":"BLOCK_OVERRUN","status":"ERROR","error_message":"Anonymous block in db/app/tables/t1_b.sql has no \"/\" line after its END; and took in the lines after it up to the end of the file, so it was not run. Add a \"/\" line after the block. Lines taken in: insert into t1 values (1);","duration_ms":0,"file_name":"db/app/tables/t1_b.sql","statement_preview":["begin","  null;","end;"]}]}'

project="${WORK}/rest_block_overrun_with_warning"
make_project "${project}" REST t1 t2
result="$(STUB_REST_MATCH=tables/t1.sql STUB_REST_RESPONSE="${REST_ERROR_BLOCK_OVERRUN_WITH_WARNING}" run_apply "${project}")"
assert_eq "REST: a block overrun next to a warning aborts the deployment with exit 1" "1" "${result%%|*}"
assert_contains "REST: a block overrun next to a warning prints the warning" \
  "db/app/tables/t1_a.sql:1:1" "$(grep -a -B1 'is not terminated' <<< "${result}")"
assert_contains "REST: a block overrun next to a warning prints the error with its file_name" \
  "db/app/tables/t1_b.sql:1:1" "$(grep -a -B1 'Lines taken in' <<< "${result}")"
assert_contains "REST: a block overrun next to a warning is printed as an ERROR" \
  "ERROR" "$(grep -a -B1 'Lines taken in' <<< "${result}" | head -1)"
assert_eq "REST: a block overrun next to a warning prints its problem line once" \
  "1" "$(grep -a -c 'db/app/tables/t1_b.sql:1:1' <<< "${result}")"

project="${WORK}/rest_not_json"
make_project "${project}" REST t1
result="$(STUB_REST_MATCH=tables/t1.sql STUB_REST_RESPONSE="<html>502 Bad Gateway</html>" run_apply "${project}")"
assert_eq "REST: a response that is not JSON aborts the deployment with exit 1" "1" "${result%%|*}"
assert_contains "REST: a response that is not JSON is printed" "502 Bad Gateway" "${result}"

# A failing hook that is not the last one in its folder used to get lost:
# only the loop's last command decided.
project="${WORK}/rest_hook_fails"
WITH_HOOKS="10_app_fails 20_app_ok" make_project "${project}" REST t1
result="$(STUB_REST_MATCH=10_app_fails STUB_REST_RESPONSE="${REST_ERROR_RESPONSE}" run_apply "${project}")"
assert_eq "REST: a failing global hook aborts the deployment with exit 1" "1" "${result%%|*}"
assert_not_contains "REST: a failing global hook runs no install file" "tables/t1.sql" "$(cat "${WORK}/stub.log")"
assert_contains "REST: a failing global hook names the hook file" "ERROR when executing .hooks/pre/10_app_fails.sql" "${result}"
assert_contains "REST: a failing global hook records the deployment as failure" \
  "failure" "$(cat "${project}/version.md" 2>/dev/null)"

project="${WORK}/rest_impapp_fails"
WITH_APP=1 make_project "${project}" REST t1
result="$(STUB_IMPAPP_RESPONSE='{"success":false,"error":true,"code":-20001,"message":"ORA-20001: workspace DEMO not found"}' run_apply "${project}")"
assert_contains "REST: the app import is sent to /impapp" "POST impapp" "$(cat "${WORK}/stub.log")"
assert_eq "REST: success:false from /impapp aborts the deployment with exit 1" "1" "${result%%|*}"
assert_contains "REST: success:false from /impapp prints the error" "ORA-20001: workspace DEMO not found" "${result}"
assert_contains "REST: success:false from /impapp records the deployment as failure" \
  "failure" "$(cat "${project}/version.md" 2>/dev/null)"

project="${WORK}/rest_impapp_ok"
WITH_APP=1 make_project "${project}" REST t1
result="$(run_apply "${project}")"
assert_eq "REST: success:true from /impapp goes on with the deployment" "0" "${result%%|*}"
# #131: the server always imports into the module's own workspace and schema,
# so apply.sh sends no target in either header form.
impapp_headers="$(grep '^IMPAPP HEADER ' "${WORK}/stub.log" | tr '[:upper:]' '[:lower:]')"
assert_contains "REST: the impapp request carries the target app id (hyphen form)" "target-app-id:" "${impapp_headers}"
assert_not_contains "REST: the impapp request carries no target_workspace header" "target_workspace" "${impapp_headers}"
assert_not_contains "REST: the impapp request carries no target-workspace header" "target-workspace" "${impapp_headers}"
assert_not_contains "REST: the impapp request carries no target_schema header" "target_schema" "${impapp_headers}"
assert_not_contains "REST: the impapp request carries no target-schema header" "target-schema" "${impapp_headers}"

#########################################
# Setting APEX apps and REST modules offline / online (#89)
#########################################

# Markers that only occur in the SQL block of the respective step. The stubs
# squeeze whitespace, so the alignment in apply.sh doesn't matter.
UNAVAILABLE_MARKER="p_application_status => 'UNAVAILABLE'"
AVAILABLE_MARKER="p_application_status => 'AVAILABLE_W_EDIT_LINK'"
NOT_PUBLISHED_MARKER="p_status => 'NOT_PUBLISHED'"
PUBLISHED_MARKER="p_status => 'PUBLISHED'"

# Runs apply.sh in project $2 (connection mode $1) with the SQL block
# containing $3 failing.
run_failing_step() {
  local conn_mode=$1 dir=$2 marker=$3
  if [[ ${conn_mode} == SQLNET ]]; then
    STUB_SQL_FAIL="${marker}" run_apply "${dir}"
  else
    STUB_REST_CONTENT_MATCH="${marker}" STUB_REST_RESPONSE="${REST_ERROR_RESPONSE}" run_apply "${dir}"
  fi
}

# The install file as the stub logs it: SQLNET runs the install file itself,
# REST sends each file it calls.
install_file_in_stub_log() {
  if [[ $1 == SQLNET ]]; then echo "init_app_1.0.0.sql"; else echo "tables/t1.sql"; fi
}

# Builds a project with the make_project switches in $7 (e.g. "WITH_REST_MODULE"),
# lets the step $2 fail via marker $3 in connection mode $1 and asserts the
# failure line $4, the exit code $5 and the record $6 in version.md. Leaves
# project and result set for further asserts.
assert_failing_step() {
  local conn_mode=$1 step=$2 marker=$3 failure_line=$4 rc=$5 record=$6 switches=$7
  local switch
  for switch in ${switches}; do local "${switch}=1"; done
  project="${WORK}/${conn_mode}_${step// /_}_fails"
  make_project "${project}" "${conn_mode}" t1
  result="$(run_failing_step "${conn_mode}" "${project}" "${marker}")"
  assert_eq "${conn_mode}: a failing ${step} ends the deployment with exit ${rc}" "${rc}" "${result%%|*}"
  assert_contains "${conn_mode}: a failing ${step} logs a failure line" "${failure_line}" "${result}"
  assert_contains "${conn_mode}: a failing ${step} records the deployment as ${record}" \
    "${record}" "$(cat "${project}/version.md" 2>/dev/null)"
}

for conn_mode in SQLNET REST; do
  assert_failing_step "${conn_mode}" "set_apps_unavailable" "${UNAVAILABLE_MARKER}" \
    "ERROR when setting APEX-App 2000 unavailable" 1 failure WITH_UNDEPLOYED_APP
  assert_not_contains "${conn_mode}: a failing set_apps_unavailable runs no install file" \
    "$(install_file_in_stub_log "${conn_mode}")" "$(cat "${WORK}/stub.log")"

  assert_failing_step "${conn_mode}" "set_rest_publish_state NOT_PUBLISHED" "${NOT_PUBLISHED_MARKER}" \
    "ERROR when setting REST publish state NOT_PUBLISHED" 1 failure WITH_REST_MODULE
  assert_not_contains "${conn_mode}: a failing set_rest_publish_state NOT_PUBLISHED runs no install file" \
    "$(install_file_in_stub_log "${conn_mode}")" "$(cat "${WORK}/stub.log")"

  assert_failing_step "${conn_mode}" "set_rest_publish_state PUBLISHED" "${PUBLISHED_MARKER}" \
    "ERROR when setting REST publish state PUBLISHED" 1 failure WITH_REST_MODULE
  assert_contains "${conn_mode}: a failing set_rest_publish_state PUBLISHED says the deployment itself was installed" \
    "the deployment itself was installed, only publishing the REST modules failed" "${result}"

  assert_failing_step "${conn_mode}" "set_apps_available" "${AVAILABLE_MARKER}" \
    "ERROR when setting APEX-App 2000 available" 0 success "WITH_UNDEPLOYED_APP WITH_REST_MODULE"
  assert_contains "${conn_mode}: a failing set_apps_available still publishes the REST modules" \
    "Setting REST publish state PUBLISHED for module m1" "${result}"

  project="${WORK}/${conn_mode}_offline_online_ok"
  WITH_UNDEPLOYED_APP=1 WITH_REST_MODULE=1 make_project "${project}" "${conn_mode}" t1
  result="$(run_apply "${project}")"
  assert_eq "${conn_mode}: setting apps and REST modules offline and online goes on with the deployment" \
    "0" "${result%%|*}"
  assert_not_contains "${conn_mode}: setting apps and REST modules offline and online logs no failure line" \
    "ERROR when setting" "${result}"
done

#########################################
# An artifact whose schemas are unknown (#160): no build.env in the instance
# and none in the artifact used to install nothing and report success
#########################################

project="${WORK}/no_build_env"
make_project "${project}" SQLNET t1
rm "${project}/build.env"
result="$(run_apply "${project}")"
assert_eq "no build.env: the deployment fails" "1" "${result%%|*}"
assert_contains "no build.env: the message names it" "build.env" "${result}"
assert_contains "no build.env: recorded as failure" "failure" "$(cat "${project}/version.md" 2>/dev/null)"
assert_eq "no build.env: nothing runs in the database" "" "$(cat "${WORK}/stub.log")"

project="${WORK}/unknown_schema"
make_project "${project}" SQLNET t1
sed 's/^APP_SCHEMA=.*/APP_SCHEMA=other/' "${project}/build.env" > "${project}/build.env.new"
mv "${project}/build.env.new" "${project}/build.env"
result="$(run_apply "${project}")"
assert_eq "install file of an unknown schema: the deployment fails" "1" "${result%%|*}"
assert_contains "install file of an unknown schema: the message names the file" "db/app/init_app_1.0.0.sql" "${result}"
assert_eq "install file of an unknown schema: nothing runs in the database" "" "$(cat "${WORK}/stub.log")"

#########################################
# An absolute DEPOT_PATH (#162)
#########################################

project="${WORK}/absolute_depot"
make_project "${project}" SQLNET t1
mv "${project}/_depot" "${WORK}/abs_depot"
sed "s|^DEPOT_PATH=.*|DEPOT_PATH=${WORK}/abs_depot|" "${project}/apply.env" > "${project}/apply.env.new"
mv "${project}/apply.env.new" "${project}/apply.env"
result="$(run_apply "${project}")"
assert_eq "absolute DEPOT_PATH: apply.sh finds and installs the artifact" "0" "${result%%|*}"
assert_contains "absolute DEPOT_PATH: the install file runs" "init_app_1.0.0.sql" "$(cat "${WORK}/stub.log")"

echo
echo "${passes} passed, ${failures} failed"
[[ ${failures} -eq 0 ]]
