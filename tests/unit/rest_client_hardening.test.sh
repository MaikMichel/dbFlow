#!/usr/bin/env bash
# Unit tests for the hardening of dbFlow's REST client (issue #134, part of
# #127):
# - secret headers (Authorization, x-dbflow-token) reach curl on stdin
#   (--config -), never as arguments, so the process list never shows them;
#   a secret header with a line break is refused
# - http:// REST URLs are refused unless REST_ALLOW_HTTP=TRUE
# - no message prints a password, the wizard does not show the stored
#   REST_OAUTH_BASIC_B64
# - setup.sh ignores <LOG_PATH>/debug_* in git and writes apply.env with mode 600
# No database needed: apply.sh runs against a stub curl in a throwaway project.
#
#   bash tests/unit/rest_client_hardening.test.sh

DBFLOW_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=../lib/common.sh
source "${DBFLOW_DIR}/tests/lib/common.sh"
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

assert_ne() {
  local name=$1 unexpected=$2 actual=$3
  if [[ "${unexpected}" != "${actual}" ]]; then pass "${name}"; else fail "${name}" "did not expect '${unexpected}'"; fi
}

assert_contains() {
  local name=$1 needle=$2 haystack=$3
  if [[ "${haystack}" == *"${needle}"* ]]; then pass "${name}"; else fail "${name}" "'${needle}' not found in: $(printf '%s' "${haystack}" | tail -n 5)"; fi
}

assert_not_contains() {
  local name=$1 needle=$2 haystack=$3
  if [[ "${haystack}" != *"${needle}"* ]]; then pass "${name}"; else fail "${name}" "'${needle}' unexpectedly found"; fi
}

# the secrets of the test projects, each one easy to find in a log
SECRET_B64="b2F1dGhjbGllbnQ6c2VjcmV0X2I2NA=="
SECRET_CLIENT_TOKEN="secret_client_token_42"
SECRET_ACCESS_TOKEN="secret_access_token_77"

#########################################
# stub curl
#########################################

STUB_BIN="${WORK}/bin"
mkdir -p "${STUB_BIN}"

# Stub curl: every call appends its arguments, one per line, to ARGS_LOG and
# what it reads with --config - (stdin) to STDIN_LOG; each call ends with a
# line "--- end of call". The OAuth token URL answers SECRET_ACCESS_TOKEN,
# GET answers api_level 4, any POST success:true. The status is printed for
# --write-out the way curl does.
cat > "${STUB_BIN}/curl" <<STUB
#!/usr/bin/env bash
access_token="${SECRET_ACCESS_TOKEN}"
STUB
cat >> "${STUB_BIN}/curl" <<'STUB'
method=GET prev="" write_out="" config_stdin=NO
for a in "$@"; do
  echo "${a}" >> "${ARGS_LOG}"
  [[ "${prev}" == "-X" ]] && method="${a}"
  [[ "${prev}" == "-w" || "${prev}" == "--write-out" ]] && write_out="${a}"
  [[ "${prev}" == "-K" || "${prev}" == "--config" ]] && [[ "${a}" == "-" ]] && config_stdin=YES
  prev="${a}"
done
echo "--- end of call" >> "${ARGS_LOG}"
if [[ ${config_stdin} == YES ]]; then
  cat >> "${STDIN_LOG}"
  echo "--- end of call" >> "${STDIN_LOG}"
fi
url="${*: -1}"
echo "${method} ${url}" >> "${CALL_LOG}"
if [[ "${url}" == */oauth/token ]]; then
  printf '%s' "{\"access_token\":\"${access_token}\",\"token_type\":\"bearer\",\"expires_in\":3600}"
elif [[ "${method}" == GET ]]; then
  printf '%s' '{"success":true,"version":"4.0.0","api_level":4}'
else
  printf '%s' '{"success":true,"log_results":[]}'
fi
if [[ -n "${write_out}" ]]; then
  write_out="${write_out//%\{http_code\}/200}"
  printf "${write_out}"
fi
exit 0
STUB
chmod +x "${STUB_BIN}/curl"

# make_project <dir> <uses_oauth> <base_url> [<extra apply.env line>...]
# A SINGLE REST project with an init artifact 1.0.0 whose install file calls
# tables/t1.sql.
make_project() {
  local dir=$1 uses_oauth=$2 base_url=$3
  shift 3
  rm -rf "${dir}"
  mkdir -p "${dir}/_depot/develop" "${dir}/stage/db/app/tables"
  ln -s "${DBFLOW_DIR}" "${dir}/.dbFlow"
  cat > "${dir}/build.env" <<ENV
PROJECT=demo
PROJECT_MODE=SINGLE
APP_SCHEMA=app
ENV
  cat > "${dir}/apply.env" <<ENV
CONN_MODE=REST
REST_SQL_URL=${base_url}/ords/app/dbflow/deploy
REST_USES_OAUTH=${uses_oauth}
REST_OAUTH_TOKEN_URL=${base_url}/ords/app/oauth/token
REST_OAUTH_BASIC_B64=${SECRET_B64}
REST_CLIENT_TOKEN=${SECRET_CLIENT_TOKEN}
REST_APP_SCHEMA=APP_DEV
REST_WORKSPACE=DEMO
DEPOT_PATH=_depot
STAGE=develop
LOG_PATH=_logs
ENV
  local line
  for line in "$@"; do echo "${line}" >> "${dir}/apply.env"; done
  grep -m1 -o 'WHENEVER SQLERROR EXIT [A-Z.]*' "${DBFLOW_DIR}/build.sh" > "${dir}/stage/db/app/init_app_1.0.0.sql"
  echo "create table t1 (id number);" > "${dir}/stage/db/app/tables/t1.sql"
  echo "@@tables/t1.sql" >> "${dir}/stage/db/app/init_app_1.0.0.sql"
  (cd "${dir}/stage" && tar -czf "${dir}/_depot/develop/init_1.0.0.tar.gz" .)
  rm -rf "${dir}/stage"
}

# run_apply <dir> [<var=value>...] : apply.sh --init 1.0.0 in CI mode; sets
# $out and $rc, the logs are in ${WORK}/{args,stdin,calls}.log
run_apply() {
  local dir=$1
  shift
  : > "${WORK}/args.log"; : > "${WORK}/stdin.log"; : > "${WORK}/calls.log"
  out="$(cd "${dir}" && env PATH="${STUB_BIN}:${PATH}" ARGS_LOG="${WORK}/args.log" STDIN_LOG="${WORK}/stdin.log" \
    CALL_LOG="${WORK}/calls.log" DBFLOW_JENKINS=1 "$@" ./.dbFlow/apply.sh --init --version 1.0.0 2>&1 < /dev/null)"
  rc=$?
}

#########################################
# secret headers go to curl on stdin
#########################################

for uses_oauth in TRUE FALSE; do
  project="${WORK}/secrets_${uses_oauth}"
  make_project "${project}" "${uses_oauth}" https://stub
  run_apply "${project}"
  assert_eq "REST_USES_OAUTH=${uses_oauth}: the deployment runs (exit 0)" "0" "${rc}"
  assert_contains "REST_USES_OAUTH=${uses_oauth}: the files are sent" "POST https://stub/ords/app/dbflow/deploy/compile" "$(cat "${WORK}/calls.log")"
  args="$(cat "${WORK}/args.log")"
  stdin="$(cat "${WORK}/stdin.log")"
  assert_not_contains "REST_USES_OAUTH=${uses_oauth}: no argument holds the client token" "${SECRET_CLIENT_TOKEN}" "${args}"
  assert_not_contains "REST_USES_OAUTH=${uses_oauth}: no argument holds an Authorization header" "uthorization" "${args}"
  assert_not_contains "REST_USES_OAUTH=${uses_oauth}: no argument holds an x-dbflow-token header" "x-dbflow-token" "${args}"
  assert_contains "REST_USES_OAUTH=${uses_oauth}: the client token arrives on stdin" "x-dbflow-token: ${SECRET_CLIENT_TOKEN}" "${stdin}"
  assert_eq "REST_USES_OAUTH=${uses_oauth}: every call to rest_compile gets the client token on stdin" \
    "$(grep -c /dbflow/deploy/ "${WORK}/calls.log")" "$(grep -c "x-dbflow-token: ${SECRET_CLIENT_TOKEN}" "${WORK}/stdin.log")"
  if [[ ${uses_oauth} == TRUE ]]; then
    assert_not_contains "OAuth: no argument holds REST_OAUTH_BASIC_B64" "${SECRET_B64}" "${args}"
    assert_not_contains "OAuth: no argument holds the access token" "${SECRET_ACCESS_TOKEN}" "${args}"
    assert_contains "OAuth: the OAuth client arrives on stdin" "Authorization: Basic ${SECRET_B64}" "${stdin}"
    assert_contains "OAuth: the access token arrives on stdin" "Authorization: Bearer ${SECRET_ACCESS_TOKEN}" "${stdin}"
  fi
done

# rest_curl <args>... : rest_curl of lib.sh against the stub curl; sets $out
# and $rc, the logs are in ${WORK}/{args,stdin,calls}.log
rest_curl_stub() {
  : > "${WORK}/args.log"; : > "${WORK}/stdin.log"; : > "${WORK}/calls.log"
  out="$(env PATH="${STUB_BIN}:${PATH}" ARGS_LOG="${WORK}/args.log" STDIN_LOG="${WORK}/stdin.log" \
    CALL_LOG="${WORK}/calls.log" bash -c "source '${DBFLOW_DIR}/lib.sh'; rest_curl \"\$@\"" _ "$@" 2>&1 </dev/null)"
  rc=$?
}

# a quoted secret header reaches curl as it is
rest_curl_stub --silent --header "x-dbflow-token: a\"b\\c" https://stub/ords/app/dbflow/deploy
assert_eq "rest_curl: a secret header with \" and \\ is sent" "0" "${rc}"
assert_contains "rest_curl: \" and \\ of a secret header are escaped in the curl config" \
  'header = "x-dbflow-token: a\"b\\c"' "$(cat "${WORK}/stdin.log")"

# every request asks for a compressed answer (#144): Akamai in front of
# oracleapex.com blocks one without accept-encoding, and curl decodes it
rest_curl_stub --silent --header "x-dbflow-token: ${SECRET_CLIENT_TOKEN}" https://stub/ords/app/dbflow/deploy
assert_eq "rest_curl: with a secret header on stdin, --compressed is passed" "1" "$(grep -cx -- '--compressed' "${WORK}/args.log")"
assert_contains "rest_curl: and the secret header still goes on stdin" "x-dbflow-token: ${SECRET_CLIENT_TOKEN}" "$(cat "${WORK}/stdin.log")"
rest_curl_stub --silent --header "accept: application/json" https://stub/ords/app/dbflow/deploy
assert_eq "rest_curl: without a secret header, --compressed is passed" "1" "$(grep -cx -- '--compressed' "${WORK}/args.log")"
assert_eq "rest_curl: and nothing is read from stdin" "" "$(cat "${WORK}/stdin.log")"

# a line break in a secret header would start a second curl config line
for brk in LF CR; do
  if [[ ${brk} == LF ]]; then nl=$'\n'; else nl=$'\r'; fi
  rest_curl_stub --silent --header "x-dbflow-token: ${SECRET_CLIENT_TOKEN}${nl}url = \"https://other\"" https://stub/ords/app/dbflow/deploy
  assert_ne "rest_curl: a secret header with a ${brk} is refused (non-zero)" "0" "${rc}"
  assert_eq "rest_curl: a secret header with a ${brk}: curl is never called" "" "$(cat "${WORK}/calls.log")"
  assert_contains "rest_curl: a secret header with a ${brk}: the message names the line break" "line break" "${out}"
  assert_not_contains "rest_curl: a secret header with a ${brk}: the message holds no secret" "${SECRET_CLIENT_TOKEN}" "${out}"
done

#########################################
# http:// only with REST_ALLOW_HTTP=TRUE
#########################################

# an http:// REST_SQL_URL, an http:// REST_OAUTH_TOKEN_URL (OAuth) and both,
# in any case: refused before the first request
for variant in sql_url token_url both upper; do
  project="${WORK}/http_${variant}"
  case ${variant} in
    sql_url)   make_project "${project}" FALSE https://stub "REST_SQL_URL=http://stub/ords/app/dbflow/deploy" ;;
    token_url) make_project "${project}" TRUE https://stub "REST_OAUTH_TOKEN_URL=http://stub/ords/app/oauth/token" ;;
    both)      make_project "${project}" TRUE http://stub ;;
    upper)     make_project "${project}" FALSE https://stub "REST_SQL_URL=HTTP://stub/ords/app/dbflow/deploy" ;;
  esac
  run_apply "${project}"
  assert_ne "http:// (${variant}) without REST_ALLOW_HTTP: apply.sh exits non-zero" "0" "${rc}"
  assert_eq "http:// (${variant}) without REST_ALLOW_HTTP: curl is never called" "" "$(cat "${WORK}/calls.log")"
  assert_contains "http:// (${variant}) without REST_ALLOW_HTTP: the message names REST_ALLOW_HTTP" "REST_ALLOW_HTTP" "${out}"
done

# no exception for localhost
project="${WORK}/http_localhost"
make_project "${project}" FALSE http://localhost:8080
run_apply "${project}"
assert_ne "http://localhost without REST_ALLOW_HTTP: apply.sh exits non-zero" "0" "${rc}"
assert_eq "http://localhost without REST_ALLOW_HTTP: curl is never called" "" "$(cat "${WORK}/calls.log")"

project="${WORK}/http_false"
make_project "${project}" FALSE http://stub "REST_ALLOW_HTTP=FALSE"
run_apply "${project}"
assert_ne "http:// with REST_ALLOW_HTTP=FALSE: apply.sh exits non-zero" "0" "${rc}"
assert_eq "http:// with REST_ALLOW_HTTP=FALSE: curl is never called" "" "$(cat "${WORK}/calls.log")"

for variant in TRUE true; do
  project="${WORK}/http_allowed_${variant}"
  make_project "${project}" TRUE http://stub "REST_ALLOW_HTTP=${variant}"
  run_apply "${project}"
  assert_eq "http:// with REST_ALLOW_HTTP=${variant} in apply.env: the deployment runs (exit 0)" "0" "${rc}"
  assert_contains "http:// with REST_ALLOW_HTTP=${variant} in apply.env: the files are sent" "POST http://stub/ords/app/dbflow/deploy/compile" "$(cat "${WORK}/calls.log")"
done

# the environment wins over apply.env (docs/adr/0002)
project="${WORK}/http_allowed_env"
make_project "${project}" FALSE http://stub
run_apply "${project}" REST_ALLOW_HTTP=TRUE
assert_eq "http:// with REST_ALLOW_HTTP=TRUE from the environment: the deployment runs (exit 0)" "0" "${rc}"
assert_contains "http:// with REST_ALLOW_HTTP=TRUE from the environment: the files are sent" "POST http://stub/ords/app/dbflow/deploy/compile" "$(cat "${WORK}/calls.log")"

#########################################
# setup.sh: .gitignore and apply.env
#########################################

COMMON=( wiz_project_mode=S wiz_build_branch=develop wiz_create_changelogs=N wiz_depot_path=_depot
         wiz_stage=develop wiz_sqlcli=sqlplus wiz_logpath=_logs wiz_clear_schema_on_init=NO )
REST=( wiz_conn_mode=REST wiz_rest_sql_url=https://example.com/ords/ws/dbflow/deploy
       wiz_rest_app_schema=foo wiz_rest_workspace=ws wiz_rest_uses_oauth=TRUE
       wiz_rest_oauth_token_url=https://example.com/ords/oauth/token wiz_rest_oauth_basic_b64=abc )
SQLNET=( wiz_conn_mode=SQLNET wiz_db_tns=localhost:1521/freepdb1 wiz_db_admin_user=sys wiz_db_app_user=foo
         wiz_db_app_pwd=app_secret wiz_db_admin_pwd=admin_secret )

# run_setup <project> <var=value>... -- <setup args>... ; sets $out and $rc
run_setup() {
  local project=$1 vars=()
  shift
  while [[ $# -gt 0 && $1 != "--" ]]; do vars+=( "$1" ); shift; done
  shift
  out="$(cd "${project}" && env -i PATH="${PATH}" HOME="${HOME}" TERM=dumb "${vars[@]}" \
           bash .dbFlow/setup.sh "$@" 2>&1 </dev/null)"
  rc=$?
}

for conn in REST SQLNET; do
  project="$(mktemp -d "${WORK}/project.XXXXXX")"
  ln -s "${DBFLOW_DIR}" "${project}/.dbFlow"
  if [[ ${conn} == REST ]]; then conn_vars=( "${REST[@]}" ); else conn_vars=( "${SQLNET[@]}" ); fi
  # a umask that would leave apply.env readable for everyone
  (umask 022; run_setup "${project}" "${COMMON[@]}" "${conn_vars[@]}" -- -g foo -w; exit ${rc})
  assert_eq "${conn}: setup.sh -g exits 0" "0" "$?"
  assert_eq "${conn}: setup.sh -g writes apply.env with mode 600" "600" "$(file_mode "${project}/apply.env")"
  assert_eq "${conn}: the generated .gitignore ignores the debug artefacts" "_logs/debug_*" \
    "$(grep -xF '_logs/debug_*' "${project}/.gitignore")"

  # rewriting an existing apply.env, which is readable for everyone
  chmod 644 "${project}/apply.env"
  (umask 022; run_setup "${project}" "${COMMON[@]}" "${conn_vars[@]}" -- -a -w; exit ${rc})
  assert_eq "${conn}: setup.sh -a exits 0" "0" "$?"
  assert_eq "${conn}: setup.sh -a rewrites an apply.env of mode 644 with mode 600" "600" "$(file_mode "${project}/apply.env")"
done

# a second -g does not add the line twice
project="$(mktemp -d "${WORK}/project.XXXXXX")"
ln -s "${DBFLOW_DIR}" "${project}/.dbFlow"
run_setup "${project}" "${COMMON[@]}" "${REST[@]}" -- -g foo -w
run_setup "${project}" "${COMMON[@]}" "${REST[@]}" -- -g foo -w -e
assert_eq "setup.sh -g twice: _logs/debug_* is in .gitignore once" "1" "$(grep -cxF '_logs/debug_*' "${project}/.gitignore")"

# a log path given as ./_logs/ is ignored as _logs/debug_*
project="$(mktemp -d "${WORK}/project.XXXXXX")"
ln -s "${DBFLOW_DIR}" "${project}/.dbFlow"
run_setup "${project}" "${COMMON[@]}" "${REST[@]}" wiz_logpath=./_logs/ -- -g foo -w
assert_eq "log path ./_logs/: the generated .gitignore ignores _logs/debug_*" "_logs/debug_*" \
  "$(grep -F 'debug_*' "${project}/.gitignore")"

#########################################
# no password in messages
#########################################

# a failing admin connection (setup.sh --install) names user and TNS, not
# the password
cat > "${STUB_BIN}/failing_sqlcli" <<'STUB'
#!/usr/bin/env bash
cat > /dev/null
echo "ORA-01017: invalid username/password; logon denied"
exit 1
STUB
chmod +x "${STUB_BIN}/failing_sqlcli"
out="$(bash -c "source '${DBFLOW_DIR}/lib.sh'; SQLCLI='${STUB_BIN}/failing_sqlcli' DB_ADMIN_USER=sys \
  DB_ADMIN_PWD=admin_secret_pwd DB_TNS=db:1521/pdb DBA_OPTION=' as sysdba'; check_admin_connection" 2>&1)"
assert_contains "a failing admin connection: the message names the user" "sys" "${out}"
assert_contains "a failing admin connection: the message names the TNS" "db:1521/pdb" "${out}"
assert_not_contains "a failing admin connection: the message holds no password" "admin_secret_pwd" "${out}"

# a failing REST run prints no secret
for uses_oauth in TRUE FALSE; do
  project="${WORK}/unreachable_${uses_oauth}"
  make_project "${project}" "${uses_oauth}" https://stub
  rm -f "${STUB_BIN}/curl.ok"; mv "${STUB_BIN}/curl" "${STUB_BIN}/curl.ok"
  printf '#!/usr/bin/env bash\necho "curl: (6) Could not resolve host: stub" >&2\nexit 6\n' > "${STUB_BIN}/curl"
  chmod +x "${STUB_BIN}/curl"
  run_apply "${project}"
  mv "${STUB_BIN}/curl.ok" "${STUB_BIN}/curl"
  assert_ne "REST_USES_OAUTH=${uses_oauth}, unreachable server: apply.sh exits non-zero" "0" "${rc}"
  assert_not_contains "REST_USES_OAUTH=${uses_oauth}, unreachable server: no client token in the output" "${SECRET_CLIENT_TOKEN}" "${out}"
  assert_not_contains "REST_USES_OAUTH=${uses_oauth}, unreachable server: no REST_OAUTH_BASIC_B64 in the output" "${SECRET_B64}" "${out}"
done

# the wizard (setup.sh -a) on a terminal does not show the stored
# REST_OAUTH_BASIC_B64 as the default of its question, Enter keeps it
project="$(mktemp -d "${WORK}/project.XXXXXX")"
ln -s "${DBFLOW_DIR}" "${project}/.dbFlow"
run_setup "${project}" "${COMMON[@]}" "${REST[@]}" wiz_rest_oauth_basic_b64="${SECRET_B64}" -- -g foo -w
wizard_script="${WORK}/wizard.sh"
printf '%s\n' "cd '${project}' && env -i PATH='${PATH}' HOME='${HOME}' TERM=dumb bash .dbFlow/setup.sh -a" > "${wizard_script}"
if [[ "$(uname)" == "Darwin" ]]; then
  out="$({ yes '' | head -n 60; sleep 2; } | script -q /dev/null bash "${wizard_script}" 2>&1 | tr -d '\r')"
else
  out="$({ yes '' | head -n 60; sleep 2; } | script -qec "bash '${wizard_script}'" /dev/null 2>&1 | tr -d '\r')"
fi
assert_contains "wizard on a terminal: asks for REST_OAUTH_BASIC_B64" "Enter REST OAuth Basic B64 value" "${out}"
assert_contains "wizard on a terminal: the question says Enter keeps the stored value" \
  "Enter REST OAuth Basic B64 value [leave blank to keep the stored value]" "$(printf '%s' "${out}" | sed $'s/\033\\[[0-9;]*m//g')"
assert_not_contains "wizard on a terminal: the question does not show REST_OAUTH_BASIC_B64" "${SECRET_B64}" "${out}"
assert_eq "wizard on a terminal: Enter keeps REST_OAUTH_BASIC_B64" "REST_OAUTH_BASIC_B64=${SECRET_B64}" \
  "$(grep '^REST_OAUTH_BASIC_B64=' "${project}/apply.env")"

echo
echo "${passes} passed, ${failures} failed"
[[ ${failures} -eq 0 ]]
