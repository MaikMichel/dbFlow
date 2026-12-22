#!/usr/bin/env bash
# Unit tests for the REST helpers of the Docker test harness (#71),
# tests/lib/rest.sh: the installer of a case's auth mode, the values the
# rest_compile installer prints for apply.env, writing them into an env file,
# the HTTP status checks, the api_level and the utPLSQL summary.
# No database and no Docker needed.
#
#   bash tests/unit/harness_rest.test.sh

DBFLOW_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/harness_rest.XXXXXX")"
trap 'rm -rf "${WORK}"' EXIT

# shellcheck source=../lib/common.sh
source "${DBFLOW_DIR}/tests/lib/common.sh"
# shellcheck source=../lib/rest.sh
source "${DBFLOW_DIR}/tests/lib/rest.sh"

failures=0
passes=0

pass() { passes=$((passes + 1)); echo "ok   - $1"; }
fail() { failures=$((failures + 1)); echo "FAIL - $1"; if [[ -n "${2:-}" ]]; then echo "       $2"; fi; }

assert_eq() {
  local name=$1 expected=$2 actual=$3
  if [[ "${expected}" == "${actual}" ]]; then pass "${name}"; else fail "${name}" "expected '${expected}', got '${actual}'"; fi
}

# assert_rc <name> <expected-rc> <command>...
assert_rc() {
  local name=$1 expected=$2 rc
  shift 2
  "$@" > "${WORK}/rc.out" 2>&1
  rc=$?
  assert_eq "${name}" "${expected}" "${rc}"
}

#########################################
# rest_install_script <auth>
#########################################

assert_eq "OAuth mode installs with install.sql" "install.sql" "$(rest_install_script oauth)"
assert_eq "token-only mode installs with install_no_oauth.sql" "install_no_oauth.sql" "$(rest_install_script token)"
assert_rc "an unknown auth mode is refused" 1 rest_install_script basic
assert_rc "an empty auth mode is refused" 1 rest_install_script ""

#########################################
# rest_base_url <auth> <ords-url> <cdn-url> (#67)
#########################################

assert_eq "the token-only case talks to ORDS through the cdn proxy" "http://nginx/ords" \
  "$(rest_base_url token http://ords:8080/ords http://nginx/ords)"
assert_eq "the OAuth case talks to ORDS directly" "http://ords:8080/ords" \
  "$(rest_base_url oauth http://ords:8080/ords http://nginx/ords)"
assert_rc "an unknown auth mode is refused" 1 rest_base_url basic http://ords:8080/ords http://nginx/ords

#########################################
# rest_install_value <install-output> <key>
#########################################

# the output of a first install with OAuth, as sqlplus prints it
cat > "${WORK}/first_install.log" <<'EOF'
>> Executing rest_compile_api_client.sql
# put the following lines into apply.env and modify URL if needed
# instance URL could not be found outside APEX: replace https://<ords-host>/ords/ with your ORDS base URL
REST_SQL_URL="https://<ords-host>/ords/t_rest_oauth/dbflow/deploy"
REST_OAUTH_TOKEN_URL="https://<ords-host>/ords/t_rest_oauth/oauth/token"
REST_OAUTH_BASIC_B64="RTJtcGZFcVozQlNRdXhBSDRBZlEwZy4uOnNhMGJQblJQSGQ4QU5sUWJORUtxSEEuLg=="
REST_CLIENT_TOKEN="3f5a0c9e1b7d4e2fa6c8b0d1e3f5a7c9b1d3e5f7a9c1b3d5e7f9a1c3e5b7d9f1"
REST_USES_OAUTH=TRUE

PL/SQL procedure successfully completed.
EOF

assert_eq "the client token of a first install" \
  "3f5a0c9e1b7d4e2fa6c8b0d1e3f5a7c9b1d3e5f7a9c1b3d5e7f9a1c3e5b7d9f1" \
  "$(rest_install_value "${WORK}/first_install.log" REST_CLIENT_TOKEN)"
assert_eq "the OAuth client's basic value, its == padding kept" \
  "RTJtcGZFcVozQlNRdXhBSDRBZlEwZy4uOnNhMGJQblJQSGQ4QU5sUWJORUtxSEEuLg==" \
  "$(rest_install_value "${WORK}/first_install.log" REST_OAUTH_BASIC_B64)"
assert_eq "an unquoted value" "TRUE" "$(rest_install_value "${WORK}/first_install.log" REST_USES_OAUTH)"
assert_eq "a key that is only a prefix of another is not matched" "" \
  "$(rest_install_value "${WORK}/first_install.log" REST_OAUTH)"

# an upgrade (the installer re-run) keeps the token and prints no new one
cat > "${WORK}/upgrade.log" <<'EOF'
REST_SQL_URL="https://<ords-host>/ords/t_rest_token/dbflow/deploy"
# REST_CLIENT_TOKEN unchanged: keep the value from your apply.env (for a new one run: exec rest_compile.rotate_client_token)
REST_USES_OAUTH=FALSE
EOF
assert_eq "the commented 'unchanged' line of an upgrade is no token" "" \
  "$(rest_install_value "${WORK}/upgrade.log" REST_CLIENT_TOKEN)"

#########################################
# env_file_set <file> <key> <value>
#########################################

cat > "${WORK}/apply.env" <<'EOF'
CONN_MODE=REST
REST_OAUTH_BASIC_B64=
REST_USES_OAUTH=TRUE
# REST_CLIENT_TOKEN=  # set to the value printed once by the rest_compile install script
DEPOT_PATH=_depot
EOF
chmod 600 "${WORK}/apply.env"

env_file_set "${WORK}/apply.env" REST_OAUTH_BASIC_B64 "YWJjOmRlZg+/=="
env_file_set "${WORK}/apply.env" REST_CLIENT_TOKEN "0a1b2c"
env_file_set "${WORK}/apply.env" REST_CLIENT_TOKEN "3d4e5f"

assert_eq "an existing assignment is replaced in place, a new one appended, a set key appears once" \
  "CONN_MODE=REST
REST_OAUTH_BASIC_B64=\"YWJjOmRlZg+/==\"
REST_USES_OAUTH=TRUE
# REST_CLIENT_TOKEN=  # set to the value printed once by the rest_compile install script
DEPOT_PATH=_depot
REST_CLIENT_TOKEN=\"3d4e5f\"" "$(cat "${WORK}/apply.env")"
assert_eq "sourcing the file gives the values back" "YWJjOmRlZg+/== 3d4e5f" \
  "$( (source "${WORK}/apply.env" && echo "${REST_OAUTH_BASIC_B64} ${REST_CLIENT_TOKEN}") )"
assert_eq "the file keeps its mode 600" "600" "$(file_mode "${WORK}/apply.env")"
assert_rc "a value with a double quote is refused" 1 env_file_set "${WORK}/apply.env" REST_CLIENT_TOKEN 'a"b'

# ADR 0008 allows an assignment indented or with export: it is replaced too,
# no stale duplicate left behind that would win when the file is sourced
cat > "${WORK}/indented.env" <<'EOF'
  REST_CLIENT_TOKEN="old-indented"
export REST_OAUTH_BASIC_B64='old-exported'
  export REST_USES_OAUTH=TRUE # set by the installer
REST_CLIENT_TOKENS=keep
REST_CLIENT_TOKEN=old-duplicate
EOF
env_file_set "${WORK}/indented.env" REST_CLIENT_TOKEN "new1"
env_file_set "${WORK}/indented.env" REST_OAUTH_BASIC_B64 "new2"
env_file_set "${WORK}/indented.env" REST_USES_OAUTH "FALSE"
assert_eq "an indented or exported assignment is replaced where it is, a duplicate removed, a longer key kept" \
  "REST_CLIENT_TOKEN=\"new1\"
REST_OAUTH_BASIC_B64=\"new2\"
REST_USES_OAUTH=\"FALSE\"
REST_CLIENT_TOKENS=keep" "$(cat "${WORK}/indented.env")"

cp "${WORK}/indented.env" "${WORK}/before_newline.env"
assert_rc "a value with a newline is refused" 1 env_file_set "${WORK}/indented.env" REST_CLIENT_TOKEN "a
b"
assert_eq "and the file is left as it was" "$(cat "${WORK}/before_newline.env")" "$(cat "${WORK}/indented.env")"

#########################################
# env_file_value <file> <key>
#########################################

# apply.env as ADR 0008 allows it, not only as the installer prints it
cat > "${WORK}/adr8.env" <<'EOF'
# a comment
  REST_CLIENT_TOKEN='single quoted'
export REST_OAUTH_BASIC_B64="YWJj+/==" # the OAuth client
    export REST_USES_OAUTH=TRUE   # trailing comment
REST_SQL_URL=http://ords:8080/ords/x/dbflow/deploy
EOF
assert_eq "a single-quoted, indented value" "single quoted" "$(env_file_value "${WORK}/adr8.env" REST_CLIENT_TOKEN)"
assert_eq "an exported value with a trailing comment" "YWJj+/==" "$(env_file_value "${WORK}/adr8.env" REST_OAUTH_BASIC_B64)"
assert_eq "an indented, exported, unquoted value with a trailing comment" "TRUE" "$(env_file_value "${WORK}/adr8.env" REST_USES_OAUTH)"
assert_eq "a plain value" "http://ords:8080/ords/x/dbflow/deploy" "$(env_file_value "${WORK}/adr8.env" REST_SQL_URL)"
assert_eq "a key the file does not set is empty" "" "$(env_file_value "${WORK}/adr8.env" REST_PROXY)"
REST_PROXY=from-the-caller
assert_eq "a variable of the caller does not leak into the value" "" "$(env_file_value "${WORK}/adr8.env" REST_PROXY)"
unset REST_PROXY

#########################################
# rest_expect_status <label> <expected> <command>...
#########################################

# stand-ins for a request: print the HTTP status as curl -w '%{http_code}' does
answers_401() { printf '401'; }
answers_200() { printf '200'; }
answers_400() { printf '400'; }
unreachable() { printf '000'; return 7; }
echo_args()   { printf '%s' "$*" > "${WORK}/args"; printf '401'; }

assert_rc "the expected 401 passes" 0 rest_expect_status "wrong token" 401 answers_401
assert_eq "and says so" "ok   - wrong token: HTTP 401" "$(cat "${WORK}/rc.out")"
assert_rc "a 200 where a 401 is expected fails" 1 rest_expect_status "wrong token" 401 answers_200
assert_eq "and names both statuses" "FAIL - wrong token: HTTP 200, expected 401" "$(head -n 1 "${WORK}/rc.out")"
assert_rc "a 401 where a 400 is expected fails" 1 rest_expect_status "target mismatch" 400 answers_401
assert_rc "the expected 400 passes" 0 rest_expect_status "target mismatch" 400 answers_400
assert_rc "an unreachable server fails, also when 000 is expected" 1 rest_expect_status "unreachable" 000 unreachable
rest_expect_status "args" 401 echo_args -H "x-dbflow-token: wrong" > /dev/null
assert_eq "the command gets its arguments" "-H x-dbflow-token: wrong" "$(cat "${WORK}/args")"

#########################################
# rest_expect_message <label> <json-file> <text>
#########################################

# a rejection of import_target, as rest_compile answers it
printf '{"success":false,"error":"Bad Request","status":400,"message":"target_workspace not_ws is not allowed: rest_compile imports only into its own workspace WS"}' \
  > "${WORK}/impapp-workspace.json"
printf '{"success":false,"error":"Bad Request","status":400,"message":"enable-warnings must be ..."}' \
  > "${WORK}/impapp-other.json"

assert_rc "the answer names the expected rejection" 0 \
  rest_expect_message "target mismatch" "${WORK}/impapp-workspace.json" "target_workspace "
assert_eq "and says so" "ok   - target mismatch: the answer names target_workspace " "$(cat "${WORK}/rc.out")"
assert_rc "an unrelated 400 fails" 1 \
  rest_expect_message "target mismatch" "${WORK}/impapp-other.json" "target_workspace "
assert_eq "and shows the answer" \
  "FAIL - target mismatch: the answer does not name target_workspace : $(cat "${WORK}/impapp-other.json")" \
  "$(cat "${WORK}/rc.out")"
assert_rc "an answer that is no rejection message fails" 1 \
  rest_expect_message "target mismatch" "${WORK}/impapp-workspace.json" "target_schema "
assert_rc "a missing answer fails" 1 \
  rest_expect_message "target mismatch" "${WORK}/none.json" "target_schema "

#########################################
# rest_api_level <json-file> / rest_pks_api_level <rest_compile.pks>
#########################################

printf '{"success":true,"version":"4.0.0","api_level":4}' > "${WORK}/health.json"
assert_eq "the api_level of GET compile" "4" "$(rest_api_level "${WORK}/health.json")"
printf '{\n  "success" : true,\n  "api_level" : 12,\n  "version" : "5.1.0"\n}\n' > "${WORK}/pretty.json"
assert_eq "a two-digit api_level in pretty-printed JSON" "12" "$(rest_api_level "${WORK}/pretty.json")"
printf '{"success":false,"error":"Unauthorized","status":401}' > "${WORK}/401.json"
assert_eq "an answer without api_level has none" "" "$(rest_api_level "${WORK}/401.json")"

cat > "${WORK}/rest_compile.pks" <<'EOF'
    -- c_version is informational: the dbFlow release that last changed
    c_version   constant varchar2(20) := '4.0.0';
    c_api_level constant pls_integer  := 5;
EOF
assert_eq "the api_level the submodule's rest_compile.pks declares" "5" "$(rest_pks_api_level "${WORK}/rest_compile.pks")"

#########################################
# utplsql_passed <log>
#########################################

cat > "${WORK}/ut_green.log" <<'EOF'
impapp without a target imports into the module's own workspace and schema [.001 sec]
keep multiline comment slash in place [.001 sec]
Finished in 2.395781 seconds
92 tests, 0 failed, 0 errored, 0 disabled, 0 warning(s)
EOF
assert_rc "a suite without failures and errors passes" 0 utplsql_passed "${WORK}/ut_green.log"

sed 's/^92 tests, 0 failed/92 tests, 1 failed/' "${WORK}/ut_green.log" > "${WORK}/ut_failed.log"
assert_rc "a failed test fails" 1 utplsql_passed "${WORK}/ut_failed.log"
assert_eq "and the summary is printed" "utPLSQL: 92 tests, 1 failed, 0 errored, 0 disabled, 0 warning(s)" "$(cat "${WORK}/rc.out")"

sed 's/0 errored/2 errored/' "${WORK}/ut_green.log" > "${WORK}/ut_errored.log"
assert_rc "an errored test fails" 1 utplsql_passed "${WORK}/ut_errored.log"

printf '0 tests, 0 failed, 0 errored, 0 disabled, 0 warning(s)\n' > "${WORK}/ut_empty.log"
assert_rc "a run of no tests fails" 1 utplsql_passed "${WORK}/ut_empty.log"

printf 'ORA-20204: Suite package rest_compile_test does not exist\n' > "${WORK}/ut_missing.log"
assert_rc "a run without a summary (suite missing) fails" 1 utplsql_passed "${WORK}/ut_missing.log"

printf '1 test, 0 failed, 0 errored, 0 disabled, 0 warning(s)\n' > "${WORK}/ut_one.log"
assert_rc "a run of one test (singular) passes" 0 utplsql_passed "${WORK}/ut_one.log"

#########################################
# rest_canary_verdict <status> <answer> <status> <answer> <file-name> (#67)
#########################################

# answers of POST compile as rest_compile gives them: file_name is the
# request's file-name header, or its legacy file_name, or null
printf '{"success":true,"file_name":null,"is_zip":false,"info":{}}' > "${WORK}/canary-null.json"
printf '{"success":true,"file_name":"harness_canary.sql","is_zip":false}' > "${WORK}/canary-named.json"
printf '{"success":false,"error":true,"code":-20001,"message":"x"}' > "${WORK}/canary-error.json"

assert_rc "the underscore header dropped and the hyphen header arrived: the canary passes" 0 \
  rest_canary_verdict 200 "${WORK}/canary-null.json" 200 "${WORK}/canary-named.json" harness_canary.sql
assert_eq "and says both" "ok   - the legacy file_name header did not arrive (file_name null)
ok   - the file-name header arrived (file_name harness_canary.sql)" "$(cat "${WORK}/rc.out")"
assert_rc "the underscore header arrived (a pass-through that keeps underscores): the canary fails" 1 \
  rest_canary_verdict 200 "${WORK}/canary-named.json" 200 "${WORK}/canary-named.json" harness_canary.sql
assert_eq "and says the proxy kept it" \
  "FAIL - the legacy file_name header arrived (file_name harness_canary.sql): the proxy keeps headers with underscores" \
  "$(head -n 1 "${WORK}/rc.out")"
assert_rc "the hyphen header dropped as well: the canary fails" 1 \
  rest_canary_verdict 200 "${WORK}/canary-null.json" 200 "${WORK}/canary-null.json" harness_canary.sql
assert_rc "a rejected request is no proof of a dropped header" 1 \
  rest_canary_verdict 401 "${WORK}/canary-null.json" 200 "${WORK}/canary-named.json" harness_canary.sql
assert_rc "an answer without success:true is no proof either" 1 \
  rest_canary_verdict 200 "${WORK}/canary-error.json" 200 "${WORK}/canary-named.json" harness_canary.sql
assert_rc "a missing answer fails" 1 \
  rest_canary_verdict 200 "${WORK}/none.json" 200 "${WORK}/canary-named.json" harness_canary.sql

#########################################
# rest_canary <answers-dir> <client-token> (#67), against a stub curl
#########################################

# a stand-in for curl behind a proxy: answers POST compile like rest_compile,
# echoing the file name it got. With STUB_PROXY=cdn the proxy drops headers
# with an underscore (nginx underscores_in_headers off), with passthrough it
# keeps them. Each call's config (stdin) goes to $WORK/stub/curl.<n>.
mkdir -p "${WORK}/stub/bin"
cat > "${WORK}/stub/bin/curl" <<'STUB'
#!/usr/bin/env bash
n=$(( $(ls "${STUB_DIR}" | grep -c '^curl\.') + 1 ))
config="$(cat)"
printf '%s\n' "${config}" > "${STUB_DIR}/curl.${n}"
printf '%s\n' "$*" >> "${STUB_DIR}/curl.${n}"
out=""
while [[ $# -gt 0 ]]; do [[ "$1" == "-o" ]] && out=$2; shift; done
name="$(printf '%s\n' "${config}" | sed -n 's/^header = "file-name: \(.*\)"$/\1/p')"
if [[ -z "${name}" && "${STUB_PROXY}" == "passthrough" ]]; then
  name="$(printf '%s\n' "${config}" | sed -n 's/^header = "file_name: \(.*\)"$/\1/p')"
fi
if [[ -n "${name}" ]]; then name="\"${name}\""; else name=null; fi
printf '{"success":true,"file_name":%s,"is_zip":false}' "${name}" > "${out}"
printf '200'
STUB
chmod +x "${WORK}/stub/bin/curl"
mkdir -p "${WORK}/canary-instance"
printf 'REST_SQL_URL="http://nginx:8080/ords/t_x/dbflow/deploy"\nREST_ALLOW_HTTP=TRUE\n' > "${WORK}/canary-instance/apply.env"

# run_canary <proxy> : rest_canary through the stub; sets $canary_rc and $canary_out
run_canary() {
  rm -rf "${WORK}/stub/calls" "${WORK}/canary-answers"
  mkdir -p "${WORK}/stub/calls"
  canary_out="$(PATH="${WORK}/stub/bin:${PATH}" STUB_DIR="${WORK}/stub/calls" STUB_PROXY=$1 \
    INSTANCE_DIR="${WORK}/canary-instance" rest_canary "${WORK}/canary-answers" "tok123" 2>&1)"
  canary_rc=$?
}

run_canary cdn
assert_eq "behind a proxy that drops underscore headers the canary passes" 0 "${canary_rc}"
assert_eq "it sends two requests" 2 "$(ls "${WORK}/stub/calls" | wc -l | tr -d ' ')"
assert_eq "the first carries only the legacy file_name header" \
  "header = \"file_name: harness_canary.sql\"" "$(grep -i 'file.name' "${WORK}/stub/calls/curl.1")"
assert_eq "the second carries only the file-name header" \
  "header = \"file-name: harness_canary.sql\"" "$(grep -i 'file.name' "${WORK}/stub/calls/curl.2")"
assert_eq "both carry the client token" "2" "$(cat "${WORK}/stub/calls"/curl.* | grep -c '^header = "x-dbflow-token: tok123"$')"
assert_eq "both are POST compile to REST_SQL_URL" "2" \
  "$(cat "${WORK}/stub/calls"/curl.* | grep -c -- '-X POST .*http://nginx:8080/ords/t_x/dbflow/deploy/compile$')"

run_canary passthrough
assert_eq "behind a plain pass-through that keeps underscores the canary fails" 1 "${canary_rc}"
assert_eq "and says why" "YES" \
  "$([[ "${canary_out}" == *"FAIL - the legacy file_name header arrived (file_name harness_canary.sql)"* ]] && echo YES || echo "${canary_out}")"

# rest_canary_request <dir> <token> <answer> <name-header> [<header>...]
# (#67): the hosted run's user-agent probe sends the canary's file-name
# request, with only its own headers added
run_canary cdn
canary_config="$(sed '$d' "${WORK}/stub/calls/curl.2")"
canary_args="$(tail -n 1 "${WORK}/stub/calls/curl.2" | sed 's| -o [^ ]*||; s|@[^ ]*|@PAYLOAD|')"
rm -rf "${WORK}/stub/calls" "${WORK}/probe-answers"
mkdir -p "${WORK}/stub/calls" "${WORK}/probe-answers"
probe_status="$(PATH="${WORK}/stub/bin:${PATH}" STUB_DIR="${WORK}/stub/calls" STUB_PROXY=cdn \
  INSTANCE_DIR="${WORK}/canary-instance" rest_canary_request "${WORK}/probe-answers" tok123 \
  "${WORK}/probe-answers/probe.json" file-name "User-Agent: dbFlow/4.0.0")"
assert_eq "the probe request is answered" "200" "${probe_status}"
assert_eq "its headers are the canary's file-name request's plus its own" "${canary_config}
header = \"User-Agent: dbFlow/4.0.0\"" "$(sed '$d' "${WORK}/stub/calls/curl.1")"
assert_eq "the same method, body and URL" "${canary_args}" \
  "$(tail -n 1 "${WORK}/stub/calls/curl.1" | sed 's| -o [^ ]*||; s|@[^ ]*|@PAYLOAD|')"
assert_eq "the same payload" "$(cat "${WORK}/canary-answers/canary.sql")" "$(cat "${WORK}/probe-answers/canary.sql" 2> /dev/null)"

#########################################
# rest_request: REST_ALLOW_HTTP and REST_PROXY of the instance's apply.env
#########################################

# request <apply.env lines> : one GET compile through the stub curl; sets
# $req_rc, $req_status and $req_call (the stub's record: config, then arguments)
request() {
  rm -rf "${WORK}/stub/calls" "${WORK}/req-instance"
  mkdir -p "${WORK}/stub/calls" "${WORK}/req-instance"
  printf '%s\n' "$1" > "${WORK}/req-instance/apply.env"
  req_status="$(PATH="${WORK}/stub/bin:${PATH}" STUB_DIR="${WORK}/stub/calls" STUB_PROXY=cdn \
    INSTANCE_DIR="${WORK}/req-instance" rest_request tok123 - "${WORK}/req.json" GET compile 2> "${WORK}/req.err")"
  req_rc=$?
  req_call="$(cat "${WORK}/stub/calls"/curl.* 2> /dev/null)"
}

request 'REST_SQL_URL="http://ords:8080/ords/t_x/dbflow/deploy"'
assert_eq "an http:// REST_SQL_URL without REST_ALLOW_HTTP is refused" 1 "${req_rc}"
assert_eq "before any request, so the token is not sent in clear text" "" "${req_call}"
assert_eq "and the refusal names REST_ALLOW_HTTP" "YES" "$(grep -q REST_ALLOW_HTTP "${WORK}/req.err" && echo YES || cat "${WORK}/req.err")"

request 'REST_SQL_URL="http://ords:8080/ords/t_x/dbflow/deploy"
REST_ALLOW_HTTP=true'
assert_eq "with REST_ALLOW_HTTP=true (case ignored) it is sent" "0 200" "${req_rc} ${req_status}"

request 'REST_SQL_URL="https://apex.example.com/ords/t_x/dbflow/deploy"'
assert_eq "https:// needs no REST_ALLOW_HTTP" "0 200" "${req_rc} ${req_status}"
assert_eq "without REST_PROXY no proxy" "" "$(grep -i proxy <<< "${req_call}")"
assert_eq "it asks for a compressed answer, as rest_curl does (#144)" "YES" \
  "$([[ " $(tail -n 1 <<< "${req_call}") " == *" --compressed "* ]] && echo YES || echo "${req_call}")"

request 'REST_SQL_URL="https://apex.example.com/ords/t_x/dbflow/deploy"
REST_PROXY="http://user:s3cret@proxy.example.com:3128"'
assert_eq "REST_PROXY goes to curl in the config on stdin" \
  'proxy = "http://user:s3cret@proxy.example.com:3128"' "$(grep '^proxy = ' <<< "${req_call}")"
assert_eq "never as an argument, which the process list shows" "1" "$(grep -c 's3cret' <<< "${req_call}")"

#########################################
# rest_access_token of tests/lib/case.sh: the OAuth token request
#########################################

# case.sh runs its steps when sourced, so only rest_access_token is taken
eval "$(sed -n '/^rest_access_token()/,/^}/p' "${DBFLOW_DIR}/tests/lib/case.sh")"
mkdir -p "${WORK}/token-stub/bin" "${WORK}/token-stub/calls" "${WORK}/token-instance"
cat > "${WORK}/token-stub/bin/curl" <<'STUB'
#!/usr/bin/env bash
cat > "${STUB_DIR}/config"
printf '%s\n' "$@" > "${STUB_DIR}/args"
printf '{"access_token":"acc123"}'
STUB
chmod +x "${WORK}/token-stub/bin/curl"
printf 'REST_OAUTH_BASIC_B64="b64client"\nREST_OAUTH_TOKEN_URL="https://apex.example.com/ords/t_x/oauth/token"\n' \
  > "${WORK}/token-instance/apply.env"
token="$(PATH="${WORK}/token-stub/bin:${PATH}" STUB_DIR="${WORK}/token-stub/calls" CASE_REST_AUTH=oauth \
  INSTANCE_DIR="${WORK}/token-instance" rest_access_token)"
assert_eq "rest_access_token: the access token of the answer" "acc123" "${token}"
assert_eq "rest_access_token: the OAuth client goes on stdin" 'header = "Authorization: Basic b64client"' \
  "$(cat "${WORK}/token-stub/calls/config")"
assert_eq "rest_access_token: it asks for a compressed answer, as rest_curl does (#144)" "1" \
  "$(grep -cx -- '--compressed' "${WORK}/token-stub/calls/args")"

#########################################
# the step numbers of tests/lib/case.sh
#########################################

# every step of every case has its own number, and its step log and files
# carry it: "step 6" means one step, whatever the case. The assert_next and
# assert_step calls of case.sh, continuation lines joined, in their order, as
# "<number> <log>"
steps="$(awk '{ if (sub(/\\$/, "")) { buf = buf $0; next } print buf $0; buf = "" }' "${DBFLOW_DIR}/tests/lib/case.sh" \
  | sed -nE 's/^[[:space:]]*assert_(next|step) ([0-9]+) ".*"\$\{STEPS_DIR\}\/([^"]*)".*/\2 \3/p')"
assert_eq "case.sh has steps" "YES" "$([[ -n "${steps}" ]] && echo YES || echo NO)"
assert_eq "no step number is used twice" "" "$(echo "${steps}" | cut -d ' ' -f 1 | sort | uniq -d)"
assert_eq "every step log starts with its step number" "" \
  "$(echo "${steps}" | while read -r nr log; do [[ "${log}" == "${nr}-"* ]] || echo "${nr} ${log}"; done)"
# the canary checks the proxy all REST steps of the token-only case go
# through: it runs right after step 1 (which installs rest_compile), so a
# failure in steps 2-10 cannot skip it, and with assert_step, so no earlier
# failure can
assert_eq "the canary (13) runs right after step 1" "1 13 2" \
  "$(echo "${steps}" | cut -d ' ' -f 1 | head -n 3 | tr '\n' ' ' | sed 's/ $//')"
assert_eq "and is never skipped (assert_step, not assert_next)" "1" \
  "$(grep -cE '^[[:space:]]*assert_step 13 ' "${DBFLOW_DIR}/tests/lib/case.sh")"

#########################################

echo
echo "${passes} passed, ${failures} failed"
[[ ${failures} -eq 0 ]]
