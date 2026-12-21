#!/usr/bin/env bash
# SINGLE helpers of the Docker test harness (#68): the SINGLE x SQLNET cases
# check the three paths of docs/adr/0007 (label folder, leftover proxy setup,
# schema password ignored).
#
# Sourced by tests/lib/case.sh (in the runner) and tests/unit/harness_single.test.sh.
# Works with bash 3.2 too, so the unit test runs on a stock macOS shell.

# what apply.sh prints once it runs a step after its preflight: a file run
# (">>> "), schema clearing, the schema install
SINGLE_STEP_PATTERN='>>> |DROPPING ALL OBJECTS|Start installing schemas|Installing objects of folder'

# single_preflight_stopped <label> <rc> <output> <schema> : passes only if
# apply.sh or exec-sql.sh (<label>) exited <rc> = 2, its <output> holds the
# preflight's message of a proxy setup to <schema> (lib.sh
# check_single_folder_is_label) and shows no step. Prints
# "ok   - <label>: exit 2, stopped by the preflight before any step" or a FAIL
# line with the reason; returns 0 or 1.
single_preflight_stopped() {
  local label=$1 rc=$2 output=$3 schema=$4 steps
  if [[ ${rc} -ne 2 ]]; then
    echo "FAIL - ${label}: exit ${rc}, expected 2 (the preflight of a leftover proxy setup)"
    return 1
  fi
  if [[ ! -f "${output}" ]] || ! grep -qF "may still connect through to ${schema} " "${output}"; then
    echo "FAIL - ${label}: exit 2, but the output does not name the proxy setup to ${schema}"
    return 1
  fi
  steps="$(grep -E -- "${SINGLE_STEP_PATTERN}" "${output}")"
  if [[ -n "${steps}" ]]; then
    echo "FAIL - ${label}: exit 2, but it ran a step before: $(echo "${steps}" | head -n 1)"
    return 1
  fi
  echo "ok   - ${label}: exit 2, stopped by the preflight before any step"
}
