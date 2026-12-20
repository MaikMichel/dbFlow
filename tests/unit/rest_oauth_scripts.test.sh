#!/usr/bin/env bash
# Unit tests for the OAuth scripts of rest_compile (issue #133, part of #127):
# - the privilege DBFLOW_REST_COMPILE_API_PRIV is bound to the module
#   com.dbflow.deploy (p_modules), keeping the pattern /dbflow/deploy/*
# - disable_oauth_protection.sql also deletes the OAuth client that
#   rest_compile_api_client.sql creates, and does not fail without it
# - the generated install.sql carries the module binding
# No database needed: these check the script text. In the database, the
# utPLSQL test rest_compile_test.oauth_privilege_protects_deploy_module
# checks user_ords_privilege_modules; test_endpoints.sh only checks that
# requests without valid credentials are refused.
#
#   bash tests/unit/rest_oauth_scripts.test.sh

DBFLOW_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
RC_DIR="${DBFLOW_DIR}/scripts/setup/rest_compile"

failures=0
passes=0

pass() { passes=$((passes + 1)); echo "ok   - $1"; }
fail() { failures=$((failures + 1)); echo "FAIL - $1"; if [[ -n "${2:-}" ]]; then echo "       $2"; fi; }

assert_matches() {
  local name=$1 regex=$2 haystack=$3
  if grep -Eiq -- "${regex}" <<< "${haystack}"; then pass "${name}"; else fail "${name}" "/${regex}/ not found"; fi
}

# a script without its line breaks and repeated blanks, lower case
flat() { tr '\n\r\t' '   ' < "$1" | tr -s ' ' | tr '[:upper:]' '[:lower:]'; }

priv="$(flat "${RC_DIR}/rest_compile_api_priv.sql")"
assert_matches "rest_compile_api_priv.sql: binds the privilege to the module com.dbflow.deploy" \
  "p_modules => l_modules_arr" "${priv}"
assert_matches "rest_compile_api_priv.sql: the module list holds com.dbflow.deploy" \
  "l_modules_arr\(1\) := 'com\.dbflow\.deploy'" "${priv}"
assert_matches "rest_compile_api_priv.sql: keeps the pattern /dbflow/deploy/*" \
  "l_patterns_arr\(1\) := '/dbflow/deploy/\*'" "${priv}"

client_name="$(sed -n "s/.*C_CLIENT_NAME[^:]*:= *'\([^']*\)'.*/\1/p" "${RC_DIR}/rest_compile_api_client.sql" | head -n 1 | tr '[:upper:]' '[:lower:]')"
disable="$(flat "${RC_DIR}/disable_oauth_protection.sql")"
assert_matches "disable_oauth_protection.sql: names the OAuth client ${client_name}" \
  "'${client_name}'" "${disable}"
assert_matches "disable_oauth_protection.sql: deletes an OAuth client" \
  "oauth\.delete_client\(" "${disable}"
assert_matches "disable_oauth_protection.sql: deletes the client only when user_ords_clients has it" \
  "from user_ords_clients" "${disable}"

install="$(flat "${RC_DIR}/install.sql")"
assert_matches "install.sql is rebuilt with the module binding" \
  "l_modules_arr\(1\) := 'com\.dbflow\.deploy'" "${install}"

echo
echo "${passes} passed, ${failures} failed"
[[ ${failures} -eq 0 ]]
