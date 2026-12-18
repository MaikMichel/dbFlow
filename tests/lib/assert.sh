#!/usr/bin/env bash
# The pass rule of the Docker test harness (#70, decided on #45):
#
# - every step exits 0, except a step that must fail: it exits non-zero with
#   the expected error
# - neither the step's output nor a *.log file written during the step
#   matches ORA-[0-9], PLS-[0-9] or SP2-[0-9]. There is no allowlist, not even
#   for ORA-24344; a step that must fail is checked only against what it expects
#
# Sourced by tests/lib/case.sh (in the runner) and tests/unit/harness_assert.test.sh.
# Works with bash 3.2 too, so the unit test runs on a stock macOS shell.
#
#   assert_step <id> <title> <expect> <step-log> <command> [<arg>...]
#     expect: ok              the command must exit 0
#             fail:<regex>    the command must exit non-zero, and its output or
#                             a log written during the step must match <regex>
#   Runs the command in a subshell with its output in <step-log>, so an exit or
#   an unbound variable in it fails the step instead of ending the caller.
#   Prints "ok   - step <id>: <title>"
#   or "FAIL - step <id>: <title>" with the reason, appends "ok:<id>:<title>" or
#   "FAIL:<id>:<title>" to ASSERT_RESULTS and returns 0 (pass) or 1 (fail).
#
#   assert_next <id> <title> <expect> <step-log> <command> [<arg>...]
#     the next step of a case: assert_step, unless an earlier step recorded in
#     ASSERT_RESULTS failed. Then the command does not run, the step prints
#     "SKIP - step <id>: <title>: an earlier step failed", appends
#     "SKIP:<id>:<title>" and returns 1. Empty ASSERT_RESULTS for a new case.
#
# Environment:
#   ASSERT_LOG_DIRS  space-separated folders whose *.log files written during
#                    the step are scanned too (the dbFlow logs)

ASSERT_ERROR_PATTERN='ORA-[0-9]|PLS-[0-9]|SP2-[0-9]'
ASSERT_RESULTS=()

# *.log files below the folders of ASSERT_LOG_DIRS that are newer than <marker>
assert_new_logs() {
  local marker=$1 dir
  for dir in ${ASSERT_LOG_DIRS:-}; do
    [[ -d "${dir}" ]] || continue
    find "${dir}" -type f -name '*.log' -newer "${marker}" 2>/dev/null
  done
}

# lines matching <regex> in the step log and the new logs, prefixed with the file
assert_grep() {
  local regex=$1 step_log=$2 marker=$3 file
  grep -E -H -- "${regex}" "${step_log}" 2>/dev/null
  while IFS= read -r file; do
    [[ -n "${file}" && "${file}" != "${step_log}" ]] || continue
    grep -E -H -- "${regex}" "${file}" 2>/dev/null
  done <<EOF
$(assert_new_logs "${marker}")
EOF
}

assert_step() {
  local id=$1 title=$2 expect=$3 step_log=$4
  shift 4
  local marker rc reason="" matches

  mkdir -p "$(dirname "${step_log}")"
  marker="${step_log}.start"
  : > "${marker}"

  ( "$@" ) > "${step_log}" 2>&1
  rc=$?

  case "${expect}" in
    ok)
      matches="$(assert_grep "${ASSERT_ERROR_PATTERN}" "${step_log}" "${marker}")"
      if [[ ${rc} -ne 0 ]]; then
        reason="exit ${rc}, expected 0"
      elif [[ -n "${matches}" ]]; then
        reason="output or log matches ${ASSERT_ERROR_PATTERN}"
      fi
      ;;
    fail:?*)
      local expected=${expect#fail:}
      matches="$(assert_grep "${expected}" "${step_log}" "${marker}")"
      if [[ ${rc} -eq 0 ]]; then
        reason="exit 0, but this step must fail with ${expected}"
        matches=""
      elif [[ -z "${matches}" ]]; then
        reason="exit ${rc}, but neither output nor log matches the expected ${expected}"
      else
        matches=""
      fi
      ;;
    *)
      reason="unknown expectation '${expect}' (ok or fail:<regex>)"
      ;;
  esac
  rm -f "${marker}"

  if [[ -z "${reason}" ]]; then
    ASSERT_RESULTS+=( "ok:${id}:${title}" )
    echo "ok   - step ${id}: ${title}"
    return 0
  fi

  ASSERT_RESULTS+=( "FAIL:${id}:${title}" )
  echo "FAIL - step ${id}: ${title}: ${reason}"
  echo "       step log: ${step_log}"
  if [[ -n "${matches}" ]]; then
    echo "${matches}" | head -n 20 | sed 's/^/       /'
  else
    tail -n 20 "${step_log}" | sed 's/^/       | /'
  fi
  return 1
}

assert_next() {
  local id=$1 title=$2 result
  for result in ${ASSERT_RESULTS[@]+"${ASSERT_RESULTS[@]}"}; do
    case "${result}" in
      FAIL:*|SKIP:*)
        ASSERT_RESULTS+=( "SKIP:${id}:${title}" )
        echo "SKIP - step ${id}: ${title}: an earlier step failed"
        return 1
        ;;
    esac
  done
  assert_step "$@"
}
