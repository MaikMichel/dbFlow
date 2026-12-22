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

# A SQLCLI stub in its own file per case, so no running stub is ever rewritten.
# The script is fixed text; it reads its message and exit code from <stub>.msg
# and <stub>.rc and saves its stdin to <stub>.stdin.
make_stub() {
  local stub="${WORK}/$1"
  cat > "${stub}" <<'STUB'
#!/usr/bin/env bash
cat > "$0.stdin"
cat "$0.msg"
exit "$(cat "$0.rc")"
STUB
  printf '%s\n' "$2" > "${stub}.msg"
  printf '%s\n' "$3" > "${stub}.rc"
  chmod +x "${stub}"
  echo "${stub}"
}

# Runs check_connection for schema folder "hr" through the SQLNET branch in a
# fresh bash that has sourced lib.sh (errexit stays on). stdout and stderr go
# to $WORK/out and $WORK/err, the exit code to $WORK/rc.
run_check() {
  local stub=$1
  rm -f "${stub}.stdin"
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

# Prints the captured stderr when the case that started at failure count $1 failed.
show_err_on_failure() {
  if [[ ${failures} -gt $1 ]]; then
    if [[ -s "${WORK}/err" ]]; then
      echo "       stderr of this case:"
      sed 's/^/       | /' "${WORK}/err"
    else
      echo "       stderr of this case: (empty)"
    fi
  fi
}

#########################################
# connection works
#########################################

before=${failures}
stub="$(make_stub sqlcli_ok "connected to schema HR" 0)"
run_check "${stub}"
assert_eq "a working connection exits 0" "0" "$(cat "${WORK}/rc")"
assert_not_contains "bash prints no here-document warning" "here-document" "$(cat "${WORK}/err")"
if [[ -f "${stub}.stdin" ]]; then
  pass "SQLCLI was called"
  assert_eq "SQLCLI gets exactly the select line and the exit line, no EOF line" \
    "select 'connected to schema '||user t from dual;|exit" \
    "$(paste -sd '|' - < "${stub}.stdin")"
  assert_not_contains "SQLCLI gets no EOF line" "EOF" "$(cat "${stub}.stdin")"
else
  fail "SQLCLI was called" "the stub never ran: ${stub}.stdin is missing"
fi
assert_contains "the success message is printed" "Connection to schema hr is working" "$(cat "${WORK}/out")"
show_err_on_failure "${before}"

#########################################
# connection fails
#########################################

before=${failures}
stub="$(make_stub sqlcli_fail "ORA-01017: invalid credential" 1)"
run_check "${stub}"
assert_eq "a failing connection exits 2" "2" "$(cat "${WORK}/rc")"
if [[ -f "${stub}.stdin" ]]; then pass "SQLCLI was called on failure"; else fail "SQLCLI was called on failure" "the stub never ran: ${stub}.stdin is missing"; fi
assert_contains "the fatal error names the schema" "Error to connect to schema hr" "$(cat "${WORK}/out")$(cat "${WORK}/err")"
assert_contains "the SQLCLI output is printed" "ORA-01017: invalid credential" "$(cat "${WORK}/out")$(cat "${WORK}/err")"
assert_not_contains "no here-document warning on failure either" "here-document" "$(cat "${WORK}/err")"
show_err_on_failure "${before}"

#########################################
echo
echo "${passes} passed, ${failures} failed"
[[ ${failures} -eq 0 ]]
