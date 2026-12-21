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

#########################################

echo
echo "${passes} passed, ${failures} failed"
[[ ${failures} -eq 0 ]]
