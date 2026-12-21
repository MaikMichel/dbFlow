#!/usr/bin/env bash
# The test cases a run of .github/workflows/harness.yml (#72) selects, printed
# as a JSON array for its matrix (one job per case):
#
#   tests/ci/matrix.sh <event> [<cases>]
#
#   push                 the smoke run: the cases with SMOKE=YES
#   pull_request         the full matrix: every case in tests/cases/
#   schedule             the full matrix (the nightly)
#   workflow_dispatch    <cases>: smoke | all | <case>,<case>,... (default smoke)
#
# The selection itself is tests/run.sh --list, so CI and a local run select the
# same cases. Exits 0, or 2 (printing nothing) on an unknown event, an unknown
# case or an empty selection, so a run never starts with an empty matrix.
# bash 3.2 compatible.

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

main() {
  local event=$1 cases=${2:-} selection
  case "${event}" in
    push) selection=smoke ;;
    pull_request|schedule) selection=all ;;
    workflow_dispatch) selection=${cases:-smoke} ;;
    *) echo "matrix.sh: unknown event '${event}'" >&2; return 2 ;;
  esac

  local list
  list="$(bash "${TESTS_DIR}/run.sh" --list "${selection}")" || return 2
  if [[ -z "${list}" ]]; then
    echo "matrix.sh: '${selection}' selects no test case" >&2
    return 2
  fi

  local name json=""
  for name in ${list}; do
    json="${json:+${json},}\"${name}\""
  done
  echo "[${json}]"
}

main "$@"
