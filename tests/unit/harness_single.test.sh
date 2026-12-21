#!/usr/bin/env bash
# Unit tests for the SINGLE helpers of the Docker test harness (#68),
# tests/lib/single.sh: whether apply.sh or exec-sql.sh stopped on a leftover
# proxy setup (docs/adr/0007) before running any step.
# No database and no Docker needed.
#
#   bash tests/unit/harness_single.test.sh

DBFLOW_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/harness_single.XXXXXX")"
trap 'rm -rf "${WORK}"' EXIT

# shellcheck source=../lib/single.sh
source "${DBFLOW_DIR}/tests/lib/single.sh"

failures=0
passes=0

pass() { passes=$((passes + 1)); echo "ok   - $1"; }
fail() { failures=$((failures + 1)); echo "FAIL - $1"; if [[ -n "${2:-}" ]]; then echo "       $2"; fi; }

assert_eq() {
  local name=$1 expected=$2 actual=$3
  if [[ "${expected}" == "${actual}" ]]; then pass "${name}"; else fail "${name}" "expected '${expected}', got '${actual}'"; fi
}

#########################################
# single_preflight_stopped <label> <rc> <output> <schema>
#########################################

# apply.sh's output when the preflight stops it (lib.sh
# check_single_folder_is_label), with the colours of a terminal
esc="$(printf '\033')"
{
  echo "${esc}[0;37m2026-12-21 10:00:00${esc}[0m: extracting file init_2.0.0.tar.gz"
  echo "${esc}[1;31mPROJECT_MODE=SINGLE: schema folder 't_single_plus' differs from DB_APP_USER 't_single_plus_depl', and t_single_plus_depl may still connect through to T_SINGLE_PLUS (3.3.x proxy setup).${esc}[0m"
  echo "${esc}[0;31mdbFlow connects as DB_APP_USER in SINGLE mode and would deploy into t_single_plus_depl, not into T_SINGLE_PLUS.${esc}[0m"
  echo "EXIT 2"
} > "${WORK}/stopped.out"

# stopped <name> <expected-rc> <rc> <output> : runs single_preflight_stopped
# for T_SINGLE_PLUS; sets $out
stopped() {
  out="$(single_preflight_stopped "apply.sh" "$3" "$4" T_SINGLE_PLUS 2>&1)"
  assert_eq "$1" "$2" "$?"
}

stopped "exit 2 with the preflight message and no step passes" 0 2 "${WORK}/stopped.out"
assert_eq "and says so" "ok   - apply.sh: exit 2, stopped by the preflight before any step" "${out}"

stopped "exit 0 fails" 1 0 "${WORK}/stopped.out"
[[ "${out}" == "FAIL - apply.sh: exit 0, expected 2"* ]] && pass "the failure names the exit code" || fail "the failure names the exit code" "${out}"

stopped "exit 1 (a failed deployment) fails" 1 1 "${WORK}/stopped.out"

grep -v 'may still connect through' "${WORK}/stopped.out" > "${WORK}/other.out"
stopped "exit 2 for another reason (no preflight message) fails" 1 2 "${WORK}/other.out"
[[ "${out}" == *"does not name the proxy setup to T_SINGLE_PLUS"* ]] && pass "the failure says the message is missing" || fail "the failure says the message is missing" "${out}"

sed 's/through to T_SINGLE_PLUS/through to T_OTHER/' "${WORK}/stopped.out" > "${WORK}/other.out"
stopped "the message for another schema fails" 1 2 "${WORK}/other.out"

for marker in ">>> db/t_single_plus/tables/t_item.sql" \
              "${esc}[0;37m2026-12-21 10:00:00${esc}[0m: DROPPING ALL OBJECTS on schema t_single_plus" \
              "${esc}[0;37m2026-12-21 10:00:00${esc}[0m: Start installing schemas" \
              "${esc}[0;37m2026-12-21 10:00:00${esc}[0m: Installing objects of folder t_single_plus to t_single_plus_depl on db:1521/FREEPDB1"; do
  { cat "${WORK}/stopped.out"; echo "${marker}"; } > "${WORK}/ran.out"
  stopped "a step in the output fails: $(echo "${marker}" | sed "s/${esc}\[[0-9;]*m//g")" 1 2 "${WORK}/ran.out"
  [[ "${out}" == *"ran a step"* ]] && pass "  and the failure says a step ran" || fail "  and the failure says a step ran" "${out}"
done

stopped "a missing output fails" 1 2 "${WORK}/none.out"

#########################################
echo
echo "${passes} passed, ${failures} failed"
[[ ${failures} -eq 0 ]]
