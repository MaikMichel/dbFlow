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

#########################################
# Preflight: leftover proxy setup in SINGLE
#########################################

# Stub sqlplus: answers the all_users lookup from STUB_EXISTING_USERS
# (space separated, upper case) and records every other script it runs.
# STUB_CONNECT_FAIL=1 makes the login fail the way sqlplus -L does.
STUB_BIN="${WORK}/bin"
mkdir -p "${STUB_BIN}"
cat > "${STUB_BIN}/sqlplus" <<'STUB'
#!/usr/bin/env bash
input="$(cat)"
if [[ -n "${STUB_CONNECT_FAIL:-}" ]]; then
  echo "ORA-01017: invalid username/password; logon denied"
  exit 1
fi
if [[ "${input}" == *all_users* ]]; then
  # read the string literal after "username =" the way Oracle would
  literal="$(echo "${input}" | sed -nE "s/.*username = '(([^']|'')*)'.*/\1/p")"
  q="'"
  literal="${literal//${q}${q}/${q}}"
  count=0
  for u in ${STUB_EXISTING_USERS:-}; do
    [[ "${literal}" == "${u}" ]] && count=1
  done
  echo "DBFLOW_USER_COUNT:${count}"
else
  echo "EXECUTED as ${*: -1}" >> "${STUB_LOG}"
fi
STUB
chmod +x "${STUB_BIN}/sqlplus"

# Creates a SINGLE project whose folder is $1 and DB_APP_USER is $2.
make_single_project() {
  local dir=$1 folder=$2 app_user=$3 conn_mode=${4:-SQLNET}
  rm -rf "${dir}"
  mkdir -p "${dir}/db/${folder}"
  ln -s "${DBFLOW_DIR}" "${dir}/.dbFlow"
  cat > "${dir}/build.env" <<ENV
PROJECT_MODE=SINGLE
APP_SCHEMA=${folder}
ENV
  cat > "${dir}/apply.env" <<ENV
DB_APP_USER=${app_user}
DB_APP_PWD="!$(echo secret | base64)"
DB_TNS=db:1521/pdb
CONN_MODE=${conn_mode}
ENV
}

# Runs exec-sql.sh in project $1 with existing users $2; prints "<exit code>|<output>".
run_exec_sql() {
  local dir=$1 users=$2 folder=$3
  local out rc
  : > "${WORK}/stub.log"
  out="$(cd "${dir}" && PATH="${STUB_BIN}:${PATH}" STUB_EXISTING_USERS="${users}" STUB_LOG="${WORK}/stub.log" STUB_CONNECT_FAIL="${4:-}" \
    ./.dbFlow/exec-sql.sh "${folder}" "select 1 from dual;" 2>&1)"
  rc=$?
  echo "${rc}|${out}"
}

project="${WORK}/single_label"
make_single_project "${project}" app APP_DEV
result="$(run_exec_sql "${project}" "APP_DEV" app)"
assert_eq "exec-sql.sh: SINGLE label folder (no user of that name) runs as DB_APP_USER" \
  "0|EXECUTED as APP_DEV/secret@db:1521/pdb" \
  "${result%%|*}|$(cat "${WORK}/stub.log")"

project="${WORK}/single_leftover"
make_single_project "${project}" app APP_DEV
result="$(run_exec_sql "${project}" "APP_DEV APP" app)"
assert_eq "exec-sql.sh: SINGLE with a user named after the folder stops with exit 2" \
  "2|" \
  "${result%%|*}|$(cat "${WORK}/stub.log")"
if [[ "${result}" == *"app"* && "${result}" == *"APP_DEV"* && "${result}" == *MULTI* ]]; then
  pass "exec-sql.sh: preflight message names folder, DB_APP_USER and the MULTI way out"
else
  fail "exec-sql.sh: preflight message names folder, DB_APP_USER and the MULTI way out" "${result}"
fi

project="${WORK}/single_same_name"
make_single_project "${project}" app_dev APP_DEV
result="$(run_exec_sql "${project}" "APP_DEV" app_dev)"
assert_eq "exec-sql.sh: folder equal to DB_APP_USER (case-insensitive) skips the check" \
  "0|EXECUTED as APP_DEV/secret@db:1521/pdb" \
  "${result%%|*}|$(cat "${WORK}/stub.log")"

project="${WORK}/single_no_connection"
make_single_project "${project}" app APP_DEV
result="$(run_exec_sql "${project}" "APP_DEV" app 1)"
if [[ "${result%%|*}" == 2 && "${result}" == *"onnect"* && "${result}" == *ORA-01017* && "${result}" != *"look up"* ]]; then
  pass "exec-sql.sh: a failing login is reported as a connection error"
else
  fail "exec-sql.sh: a failing login is reported as a connection error" "${result}"
fi

# The same check, as apply.sh calls it from lib.sh.
preflight() {
  # $1: env assignments, $2: existing users, $3: folder (default app)
  in_lib "export PATH='${STUB_BIN}':\$PATH STUB_EXISTING_USERS=\"$2\" STUB_LOG='${WORK}/stub.log'; SQLCLI=sqlplus; \
DB_TNS=db:1521/pdb; DB_APP_PWD=secret; $1; (check_single_folder_is_label \"${3:-app}\"); echo \"rc=\$?\"" | tail -1
}

assert_eq "lib preflight: SINGLE/SQLNET label folder goes on" \
  "rc=0" "$(preflight 'PROJECT_MODE=SINGLE; CONN_MODE=SQLNET; DB_APP_USER=APP_DEV' 'APP_DEV')"
assert_eq "lib preflight: SINGLE/SQLNET leftover proxy setup exits 2" \
  "rc=2" "$(preflight 'PROJECT_MODE=SINGLE; CONN_MODE=SQLNET; DB_APP_USER=APP_DEV' 'APP_DEV APP')"
assert_eq "lib preflight: REST mode skips the check" \
  "rc=0" "$(preflight 'PROJECT_MODE=SINGLE; CONN_MODE=REST; DB_APP_USER=APP_DEV' 'APP_DEV APP')"
assert_eq "lib preflight: MULTI skips the check" \
  "rc=0" "$(preflight 'PROJECT_MODE=MULTI; CONN_MODE=SQLNET; DB_APP_USER=APP_DEV' 'APP_DEV APP')"
assert_eq "lib preflight: a quote in the folder name is escaped in the lookup" \
  "rc=2" "$(preflight 'PROJECT_MODE=SINGLE; CONN_MODE=SQLNET; DB_APP_USER=APP_DEV' "APP_DEV O'NEIL" "o'neil")"

echo
echo "${passes} passed, ${failures} failed"
[[ ${failures} -eq 0 ]]
