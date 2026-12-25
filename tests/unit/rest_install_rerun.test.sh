#!/usr/bin/env bash
# Unit tests for issue #75 (decisions on #49): the rest_compile installer is
# re-runnable (an upgrade = re-running the current installer) and its build is
# reproducible, so the drift check can compare it with the committed files.
# - build_install.sh writes the same install*.sql wherever it is started from,
#   without a timestamp, the header naming only the def file
# - the committed install*.sql are what build_install.sh builds from the sources
# - rest_compile_logs.sql drops the table in PL/SQL (ORA-00942 ignored), not
#   with the 23ai-only "drop table if exists"
# - rest_compile_api_role.sql creates the role only when it is missing
# - rest_compile_api_client.sql grants the role on every run when it is missing
# - .github/workflows/drift-check.yml: job drift-check, no path filter on PRs
# No database needed: these check the build output and the script text. The
# re-run in a database was checked by hand on 23ai (see #75).
#
#   bash tests/unit/rest_install_rerun.test.sh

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
assert_not_matches() {
  local name=$1 regex=$2 haystack=$3
  if grep -Eiq -- "${regex}" <<< "${haystack}"; then fail "${name}" "/${regex}/ found"; else pass "${name}"; fi
}

# a script without its line breaks and repeated blanks, lower case
flat() { tr '\n\r\t' '   ' < "$1" | tr -s ' ' | tr '[:upper:]' '[:lower:]'; }

TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT

# build in a copy, once from the repo root and once from inside the folder
build_copy() {
  local dest=$1 start=$2
  mkdir -p "${dest}"
  cp "${RC_DIR}"/*.def "${RC_DIR}"/*.sql "${RC_DIR}"/*.pks "${RC_DIR}"/*.pkb "${RC_DIR}/build_install.sh" "${dest}/"
  ( cd "${start:-${dest}}" && bash "${dest}/build_install.sh" > /dev/null )
}
build_copy "${TMP}/a" "${TMP}"
sleep 1
build_copy "${TMP}/b" "${TMP}/b"

for f in install.sql install_no_oauth.sql; do
  if cmp -s "${TMP}/a/${f}" "${TMP}/b/${f}"; then
    pass "build_install.sh: ${f} is the same, whenever and wherever it is built"
  else
    fail "build_install.sh: ${f} is the same, whenever and wherever it is built" "$(diff "${TMP}/a/${f}" "${TMP}/b/${f}" | head -n 6)"
  fi
  assert_not_matches "build_install.sh: ${f} has no timestamp" "generated at" "$(head -n 5 "${TMP}/a/${f}")"
  if cmp -s "${TMP}/a/${f}" "${RC_DIR}/${f}"; then
    pass "committed ${f} is what build_install.sh builds from the sources"
  else
    fail "committed ${f} is what build_install.sh builds from the sources" "run scripts/setup/rest_compile/build_install.sh"
  fi
done
assert_matches "build_install.sh: the header names only the def file" \
  "^-- Source definition: install\.def$" "$(head -n 5 "${TMP}/a/install.sql")"
assert_matches "build_install.sh: the header names only the def file (no OAuth)" \
  "^-- Source definition: install_no_oauth\.def$" "$(head -n 5 "${TMP}/a/install_no_oauth.sql")"

logs="$(flat "${RC_DIR}/rest_compile_logs.sql")"
assert_not_matches "rest_compile_logs.sql: no 23ai-only drop table if exists" \
  "drop table if exists" "${logs}"
assert_matches "rest_compile_logs.sql: drops the table in PL/SQL" \
  "execute immediate 'drop table rest_compile_logs[^']*'" "${logs}"
assert_matches "rest_compile_logs.sql: ignores ORA-00942 (table does not exist)" \
  "-942" "${logs}"
assert_matches "rest_compile_logs.sql: then creates the table" \
  "end; / create table rest_compile_logs" "${logs}"

role="$(flat "${RC_DIR}/rest_compile_api_role.sql")"
assert_matches "rest_compile_api_role.sql: names the role once, in a constant C_ROLE_NAME" \
  "c_role_name constant varchar2\(100\) := 'dbflow_rest_compile_api_role';" "${role}"
assert_matches "rest_compile_api_role.sql: looks the role up in user_ords_roles" \
  "from user_ords_roles where name = c_role_name" "${role}"
assert_matches "rest_compile_api_role.sql: creates the role only when it is missing" \
  "if l_exists = 0 then ords\.create_role\( p_role_name => c_role_name" "${role}"

client="$(flat "${RC_DIR}/rest_compile_api_client.sql")"
assert_matches "rest_compile_api_client.sql: C_CLIENT_NAME is a constant" \
  "c_client_name constant varchar2\(100\) := 'dbflow_rest_compile_api_client';" "${client}"
assert_matches "rest_compile_api_client.sql: looks the grant up in user_ords_client_roles" \
  "from user_ords_client_roles where client_name = c_client_name and role_name = c_role_name" "${client}"
assert_matches "rest_compile_api_client.sql: grants the role after the client block, on every run when missing" \
  "end if; [^;]*select count\(\*\) into l_has_role from user_ords_client_roles .* if l_has_role = 0 then oauth\.grant_client_role\(" "${client}"
grants="$(grep -o "oauth\.grant_client_role(" <<< "${client}" | wc -l | tr -d ' ')"
if [[ "${grants}" == "1" ]]; then
  pass "rest_compile_api_client.sql: one grant_client_role, not a second one for new clients"
else
  fail "rest_compile_api_client.sql: one grant_client_role, not a second one for new clients" "found ${grants}"
fi

# the drift check (#75, amended by #77: a required check on master)
WF="${DBFLOW_DIR}/.github/workflows/drift-check.yml"
if [[ -f "${WF}" ]]; then
  wf="$(cat "${WF}")"
  # the on: block, up to the next top-level key
  wf_on="$(awk '/^on:/{f=1;next} f&&/^[a-z]/{exit} f' "${WF}")"
  wf_pr="$(awk '/^  pull_request:/{f=1;next} f&&/^  [a-z]/{exit} f' <<< "${wf_on}")"
  wf_push="$(awk '/^  push:/{f=1;next} f&&/^  [a-z]/{exit} f' <<< "${wf_on}")"
  pass "drift-check.yml exists"
  assert_matches "drift-check.yml: the job is named drift-check, exactly" \
    "^  drift-check:$" "${wf}"
  assert_matches "drift-check.yml: its check name is drift-check" \
    "^    name: drift-check$" "${wf}"
  assert_matches "drift-check.yml: runs on push to develop" "- develop" "${wf_push}"
  assert_matches "drift-check.yml: runs on push to master" "- master" "${wf_push}"
  assert_matches "drift-check.yml: push is path-filtered to scripts/setup/rest_compile/**" \
    "paths:.*scripts/setup/rest_compile/\*\*" "$(tr '\n' ' ' <<< "${wf_push}")"
  assert_matches "drift-check.yml: runs on pull requests" "^  pull_request:" "${wf_on}"
  assert_not_matches "drift-check.yml: no path filter on pull requests, so a PR into master always gets a result" \
    "paths" "${wf_pr}"
  assert_matches "drift-check.yml: PRs not into master only when they touch scripts/setup/rest_compile/" \
    'BASE_REF: \$\{\{ github\.event\.pull_request\.base\.ref \}\}.*"\$\{BASE_REF\}" == "master"' "$(tr '\n' ' ' <<< "${wf}")"
  assert_matches "drift-check.yml: runs build_install.sh" \
    "scripts/setup/rest_compile/build_install\.sh" "${wf}"
  assert_matches "drift-check.yml: fails on a difference of the installers" \
    "git diff --exit-code scripts/setup/rest_compile/install\*\.sql" "${wf}"
else
  fail "drift-check.yml exists" "${WF} not found"
fi

# the client token is printed only once: SQL*Plus and SQLcl must show it, in one line (#161)
for f in install.sql install_no_oauth.sql; do
  head_part="$(sed '/^prompt >> Executing/q' "${RC_DIR}/${f}")"
  assert_matches "${f}: server output is switched on before the first file" "^set serveroutput on" "${head_part}"
  assert_matches "${f}: lines are not wrapped at 80 characters" "^set linesize [0-9]{4}" "${head_part}"
done

echo
echo "${passes} passed, ${failures} failed"
[[ ${failures} -eq 0 ]]
