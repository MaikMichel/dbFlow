#!/usr/bin/env bash
# Unit tests for issue #139: the schema connection check (check_connection in
# lib.sh, SQLNET branch) sends exactly its two lines to ${SQLCLI}, with no
# stray EOF line (bash 3.2) and no here-document warning (bash 5).
# SQLCLI is replaced by a stub. No database needed.
#
#   bash tests/unit/connection_check_heredoc.test.sh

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
  if [[ "${haystack}" == *"${needle}"* ]]; then pass "${name}"; else fail "${name}" "expected to find '${needle}' in: ${haystack}"; fi
}

assert_not_contains() {
  local name=$1 needle=$2 haystack=$3
  if [[ "${haystack}" != *"${needle}"* ]]; then pass "${name}"; else fail "${name}" "did not expect '${needle}' in: ${haystack}"; fi
}

# A SQLCLI stub: saves its stdin to $WORK/stdin, prints $1 and exits with $2.
make_stub() {
  local stub="${WORK}/sqlcli_stub"
  cat > "${stub}" <<STUB
#!/usr/bin/env bash
cat > "${WORK}/stdin"
printf '%s\n' "$1"
exit $2
STUB
  chmod +x "${stub}"
  echo "${stub}"
}

# Runs check_connection for schema folder "hr" through the SQLNET branch in a
# fresh bash that has sourced lib.sh (errexit stays on). stdout and stderr go
# to $WORK/out and $WORK/err, the exit code to $WORK/rc.
run_check() {
  local stub=$1
  rm -f "${WORK}/stdin"
  (cd "${WORK}" && SQLCLI="${stub}" bash -c "
    source '${DBFLOW_DIR}/lib.sh'
    CONN_MODE=SQLNET
    PROJECT_MODE=MULTI
    DB_APP_USER=hr
    DB_APP_PWD=secret
    DB_TNS=localhost:1521/freepdb1
    check_connection hr
  " >"${WORK}/out" 2>"${WORK}/err")
  echo $? > "${WORK}/rc"
}

#########################################
# connection works
#########################################

run_check "$(make_stub "connected to schema HR" 0)"
assert_eq "a working connection exits 0" "0" "$(cat "${WORK}/rc")"
assert_not_contains "bash prints no here-document warning" "here-document" "$(cat "${WORK}/err")"
assert_eq "SQLCLI gets exactly the select line and the exit line, no EOF line" \
  "select 'connected to schema '||user t from dual;|exit" \
  "$(paste -sd '|' - < "${WORK}/stdin")"
assert_not_contains "SQLCLI gets no EOF line" "EOF" "$(cat "${WORK}/stdin")"
assert_contains "the success message is printed" "Connection to schema hr is working" "$(cat "${WORK}/out")"

#########################################
# connection fails
#########################################

run_check "$(make_stub "ORA-01017: invalid credential" 1)"
assert_eq "a failing connection exits 2" "2" "$(cat "${WORK}/rc")"
assert_contains "the fatal error names the schema" "Error to connect to schema hr" "$(cat "${WORK}/out")$(cat "${WORK}/err")"
assert_contains "the SQLCLI output is printed" "ORA-01017: invalid credential" "$(cat "${WORK}/out")$(cat "${WORK}/err")"
assert_not_contains "no here-document warning on failure either" "here-document" "$(cat "${WORK}/err")"

#########################################
echo
echo "${passes} passed, ${failures} failed"
[[ ${failures} -eq 0 ]]
