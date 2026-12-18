#!/usr/bin/env bash
# Unit tests for the pass rule of the Docker test harness (#70), tests/lib/assert.sh:
# a step passes when it exits 0 (or, for a step that must fail, exits
# non-zero with the expected error), and neither its output nor a log file
# written during the step matches ORA-/PLS-/SP2-. No allowlist.
# No database and no Docker needed.
#
#   bash tests/unit/harness_assert.test.sh

DBFLOW_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT

# shellcheck source=../lib/assert.sh
source "${DBFLOW_DIR}/tests/lib/assert.sh"

failures=0
passes=0

pass() { passes=$((passes + 1)); echo "ok   - $1"; }
fail() { failures=$((failures + 1)); echo "FAIL - $1"; if [[ -n "${2:-}" ]]; then echo "       $2"; fi; }

assert_eq() {
  local name=$1 expected=$2 actual=$3
  if [[ "${expected}" == "${actual}" ]]; then pass "${name}"; else fail "${name}" "expected '${expected}', got '${actual}'"; fi
}

# step <expect> <command>... : runs assert_step on a fresh step log and log
# folder; sets $rc (0 pass, 1 fail) and $report (what assert_step printed)
LOGS="${WORK}/logs"
step() {
  local expect=$1
  shift
  rm -rf "${LOGS}" && mkdir -p "${LOGS}"
  ASSERT_LOG_DIRS="${LOGS}"
  report="$(assert_step 9 "a step" "${expect}" "${WORK}/step.log" "$@" 2>&1)"
  rc=$?
}

# commands for the steps
say() { echo "$*"; }
say_fail() { echo "$*"; return 1; }
write_log() { echo "$2" > "${LOGS}/$1"; }

#########################################
# a step that must succeed
#########################################

step ok say "all fine"
assert_eq "exit 0 and clean output passes" "0" "${rc}"
[[ "${report}" == "ok   - step 9: a step"* ]] && pass "a pass is reported as ok with the step" || fail "a pass is reported as ok with the step" "${report}"
assert_eq "the step log holds the output" "all fine" "$(cat "${WORK}/step.log")"

step ok say_fail "boom"
assert_eq "a non-zero exit fails" "1" "${rc}"
[[ "${report}" == "FAIL - step 9: a step"*"exit 1"* ]] && pass "a failure names the step and the exit code" || fail "a failure names the step and the exit code" "${report}"

for err in "ORA-00942: table or view does not exist" "PLS-00201: identifier must be declared" \
           "SP2-0310: unable to open file" "ORA-24344: success with compilation error"; do
  step ok say "${err}"
  assert_eq "exit 0 with '${err%%:*}' in the output fails" "1" "${rc}"
done
[[ "${report}" == *"ORA-24344"* ]] && pass "a failure shows the matching line" || fail "a failure shows the matching line" "${report}"

step ok say "ORA-00942 in lower case: ora-00942"
assert_eq "an ORA- in the output fails also inside a line" "1" "${rc}"

step ok say "ORACLE and ORA-XX are no errors"
assert_eq "ORA- without a digit passes" "0" "${rc}"

step ok write_log apply.log "ORA-01031: insufficient privileges"
assert_eq "an ORA- in a log written during the step fails" "1" "${rc}"
[[ "${report}" == *"apply.log"* ]] && pass "a failure names the log file" || fail "a failure names the log file" "${report}"

mkdir -p "${LOGS}/sub"
step ok write_log sub/deep.log "PLS-00103: Encountered the symbol"
assert_eq "a log in a subfolder is scanned" "1" "${rc}"

rm -rf "${LOGS}" && mkdir -p "${LOGS}"
echo "ORA-00955: name is already used" > "${LOGS}/old.log"
touch -t 202001010000 "${LOGS}/old.log"
ASSERT_LOG_DIRS="${LOGS}"
report="$(assert_step 9 "a step" ok "${WORK}/step.log" say "fine" 2>&1)"
rc=$?
assert_eq "a log written before the step is not scanned" "0" "${rc}"

step ok write_log notes.txt "ORA-00942"
assert_eq "only *.log files are scanned" "0" "${rc}"

ASSERT_LOG_DIRS="${WORK}/does-not-exist"
report="$(assert_step 9 "a step" ok "${WORK}/step.log" say "fine" 2>&1)"
rc=$?
assert_eq "a log folder that does not exist is no error" "0" "${rc}"

#########################################
# a step that must fail
#########################################

step "fail:ORA-00955" say_fail "ORA-00955: name is already used by an existing object"
assert_eq "must fail: non-zero with the expected error passes" "0" "${rc}"

step "fail:ORA-00955" say "ORA-00955: name is already used by an existing object"
assert_eq "must fail: exit 0 fails even with the expected error" "1" "${rc}"
[[ "${report}" == *"exit 0"* ]] && pass "must fail: exit 0 is named in the report" || fail "must fail: exit 0 is named in the report" "${report}"

step "fail:ORA-00955" say_fail "ORA-01017: invalid username/password"
assert_eq "must fail: non-zero with another error fails" "1" "${rc}"
[[ "${report}" == *"ORA-00955"* ]] && pass "must fail: the report names the expected error" || fail "must fail: the report names the expected error" "${report}"

step "fail:ORA-00955" say_fail "ORA-00955: name is already used" "ORA-00942: table or view does not exist"
assert_eq "must fail: is checked only against what it expects" "0" "${rc}"

step "fail:ORA-00955" write_log apply.log "ORA-00955: name is already used"
assert_eq "must fail: the expected error in a log, but exit 0, fails" "1" "${rc}"

failing_with_log() { echo "ORA-00955: name is already used" > "${LOGS}/apply.log"; return 1; }
step "fail:ORA-00955" failing_with_log
assert_eq "must fail: the expected error may be in a log written during the step" "0" "${rc}"

step "bogus" say "x"
assert_eq "an unknown expectation fails the step" "1" "${rc}"

#########################################
# a step that ends the shell fails, the caller goes on
#########################################

exits() { echo "$*"; exit 3; }
unbound() { set -o nounset; echo "${NOT_SET_ANYWHERE}"; }

step ok exits "bye"
assert_eq "a step that calls exit fails" "1" "${rc}"
[[ "${report}" == "FAIL - step 9: a step"*"exit 3"* ]] && pass "an exit in a step is reported with its code" || fail "an exit in a step is reported with its code" "${report}"

ASSERT_RESULTS=()
ASSERT_LOG_DIRS="${WORK}/none"
assert_step 1 "exits" ok "${WORK}/1.log" exits "bye" > /dev/null
assert_step 2 "unbound" ok "${WORK}/2.log" unbound > /dev/null
assert_eq "after an exit or an unbound variable in a step, the caller records both" "FAIL:1:exits FAIL:2:unbound" "${ASSERT_RESULTS[*]}"

#########################################
# the summary
#########################################

ASSERT_RESULTS=()
ASSERT_LOG_DIRS="${WORK}/none"
assert_step 1 "first" ok "${WORK}/1.log" say ok > /dev/null
assert_step 2 "second" ok "${WORK}/2.log" say_fail no > /dev/null
assert_eq "assert_step records every result" "ok:1:first FAIL:2:second" "${ASSERT_RESULTS[*]}"

#########################################
# the steps of a case: after a failure, every later step is reported as SKIP
#########################################

# a step runs in a subshell, so it records that it ran in a file
RAN="${WORK}/ran"
: > "${RAN}"
mark() { echo "$1" >> "${RAN}"; }
ran() { tr '\n' ' ' < "${RAN}"; }

ASSERT_RESULTS=()
assert_next 1 "first" ok "${WORK}/1.log" mark 1 > /dev/null
rc=$?
assert_eq "assert_next runs a step while none failed" "0" "${rc}"
assert_next 2 "second" ok "${WORK}/2.log" say_fail no > /dev/null
report="$(assert_next 3 "third" ok "${WORK}/3.log" mark 3)"
rc=$?
assert_next 3 "third" ok "${WORK}/3.log" mark 3 > /dev/null
assert_next 4 "fourth" "fail:ORA-00955" "${WORK}/4.log" mark 4 > /dev/null
assert_eq "a step after a failed one does not run" "1 " "$(ran)"
assert_eq "a skipped step returns 1, so the case fails" "1" "${rc}"
assert_eq "a skipped step is reported as SKIP" "SKIP - step 3: third: an earlier step failed" "${report}"
assert_eq "assert_next records every later step as SKIP" "ok:1:first FAIL:2:second SKIP:3:third SKIP:4:fourth" "${ASSERT_RESULTS[*]}"

ASSERT_RESULTS=()
assert_next 1 "first" ok "${WORK}/1.log" mark again > /dev/null
rc=$?
assert_eq "a new case (ASSERT_RESULTS emptied) runs its steps again" "0" "${rc}"

#########################################
echo
echo "${passes} passed, ${failures} failed"
[[ ${failures} -eq 0 ]]
