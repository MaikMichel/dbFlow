#!/usr/bin/env bash
# Structural tests for the release checklist (issue #83): the release PR
# template .github/PULL_REQUEST_TEMPLATE/release.md, opened with
#   gh pr create --base master --head develop --template release.md --title "Release <version>"
# No GitHub needed: they read the template only.
#
#   bash tests/unit/release_template.test.sh

DBFLOW_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TEMPLATE="${DBFLOW_DIR}/.github/PULL_REQUEST_TEMPLATE/release.md"

failures=0
passes=0

pass() { passes=$((passes + 1)); echo "ok   - $1"; }
fail() { failures=$((failures + 1)); echo "FAIL - $1"; if [[ -n "${2:-}" ]]; then echo "       $2"; fi; }

assert_true() {
  local name=$1; shift
  if "$@"; then pass "${name}"; else fail "${name}"; fi
}

file_has() { [[ -f "$1" ]] && grep -Eq -- "$2" "$1"; }
file_lacks() { [[ -f "$1" ]] && ! grep -Eq -- "$2" "$1"; }

# Line number of the first line matching a pattern (empty if none).
line_of() { [[ -f "${TEMPLATE}" ]] && grep -En -- "$1" "${TEMPLATE}" | head -1 | cut -d: -f1; }

# The patterns, in the order the checklist must list them.
in_order() {
  local prev=0 pattern line
  for pattern in "$@"; do
    line=$(line_of "${pattern}")
    if [[ -z "${line}" ]]; then echo "       missing: ${pattern}"; return 1; fi
    if (( line <= prev )); then echo "       out of order: ${pattern}"; return 1; fi
    prev=${line}
  done
}

assert_true "template exists" test -f "${TEMPLATE}"

assert_true "checklist items come in the ticket's order" in_order \
  '^## Before opening this PR' \
  '^- \[ \] .*CHANGELOG\.md.*## \[<version> - <planned date>\]' \
  '^- \[ \] Only if .*scripts/setup/rest_compile/.*c_version' \
  '^- \[ \] A full matrix green on the current .develop. head' \
  '^## On this PR' \
  '^1\. \[ \] .*harness.*drift-check.*docs' \
  '^2\. \[ \] Sign-off for the Hosted run.*tests/manual/hosted-rest\.sh' \
  '^3\. \[ \] Sign-off for the smoke run on macOS.*tests/run\.sh --host --smoke' \
  '^4\. .*only touches .CHANGELOG\.md. or .docs/. keeps the sign-offs' \
  '^5\. \[ \] CHANGELOG date still right' \
  '^6\. \[ \] Merged with a \*\*merge commit\*\*' \
  '^## After the merge' \
  '^7\. \[ \] Annotated tag .<version>. on the merge commit' \
  '^8\. \[ \] GitHub Release' \
  '^9\. \[ \] .docs\.yml. deployed' \
  '^10\. \[ \] .git push origin master:develop.' \
  'docs go live by publishing the release'

assert_true "no 4.0.0-specific text" file_lacks "${TEMPLATE}" '4\.0\.0'
assert_true "uses <version> placeholders" file_has "${TEMPLATE}" '<version>'
assert_true "c_version step is conditional" file_has "${TEMPLATE}" '^- \[ \] Only if .*changed since the last tag'
assert_true "sign-off rule: any other commit repeats 2 and 3" file_has "${TEMPLATE}" 'any other commit means doing 2 and 3 again'
assert_true "sign-off rule: hosted run waivable only for the instance" file_has "${TEMPLATE}" 'never one caused by dbFlow'
assert_true "sign-off rule: macOS smoke run can't be waived" file_has "${TEMPLATE}" "smoke run on macOS can't be waived"
assert_true "sign-off rule: missing or failed sign-off blocks the merge" file_has "${TEMPLATE}" 'missing or failed sign-off blocks the merge'
assert_true "sign-off comment format" file_has "${TEMPLATE}" 'summary.*SHA.*date.*environment'
assert_true "docs.yml by hand between releases" file_has "${TEMPLATE}" 'workflow_dispatch.*from .master.'

echo
echo "${passes} passed, ${failures} failed"
[[ ${failures} -eq 0 ]]
