#!/usr/bin/env bash
# Unit tests for rewriting files in place (issue #98, follow-up to #93):
# `rewrite_file <file> <sed-expr>` in lib.sh replaces the file only when sed
# succeeds; on failure the file stays as it is, no <file>.tmp is left behind
# and it returns non-zero, so callers under errexit stop.
# Works with GNU (Linux) and BSD (macOS) sed. No database needed.
#
#   bash tests/unit/rewrite_file.test.sh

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

assert_ne() {
  local name=$1 unexpected=$2 actual=$3
  if [[ "${unexpected}" != "${actual}" ]]; then pass "${name}"; else fail "${name}" "did not expect '${unexpected}'"; fi
}

assert_no_tmp() {
  local name=$1 dir=$2 found
  found="$(find "${dir}" -name '*.tmp')"
  if [[ -z "${found}" ]]; then pass "${name}"; else fail "${name}" "left behind: ${found}"; fi
}

# Creates a fresh dir with file.txt holding the given content, prints its path.
make_dir() {
  local dir
  dir="$(mktemp -d "${WORK}/dir.XXXXXX")"
  printf '%s\n' "$1" > "${dir}/file.txt"
  echo "${dir}"
}

# Runs a snippet in a fresh bash in dir $1 that has sourced lib.sh.
in_lib() {
  (cd "$1" && bash -c "source '${DBFLOW_DIR}/lib.sh'; set +o errexit; $2" 2>&1)
}

#########################################
# rewrite_file: success
#########################################

dir="$(make_dir "<<< one
<<< two")"
in_lib "${dir}" 'rewrite_file file.txt "s/^<<< //"' >/dev/null
assert_eq "success: rewrite_file returns 0" "0" "$?"
assert_eq "success: the file holds the rewritten content" "one
two" "$(cat "${dir}/file.txt")"
assert_no_tmp "success: no file.txt.tmp is left behind" "${dir}"

#########################################
# rewrite_file: failure
#########################################

# an unterminated s command: GNU and BSD sed both reject it
dir="$(make_dir "keep me")"
in_lib "${dir}" 'rewrite_file file.txt "s/keep/drop"' >/dev/null
assert_ne "bad expression: rewrite_file returns non-zero" "0" "$?"
assert_eq "bad expression: the file stays unchanged" "keep me" "$(cat "${dir}/file.txt")"
assert_no_tmp "bad expression: no file.txt.tmp is left behind" "${dir}"

# a value with / in the replacement ends the s command early, like a
# project name in setup.sh would (#98)
dir="$(make_dir "^workspace")"
in_lib "${dir}" 'name="a/b"; rewrite_file file.txt "s/\^workspace/${name}/g"' >/dev/null
assert_ne "value with /: rewrite_file returns non-zero" "0" "$?"
assert_eq "value with /: the file stays unchanged" "^workspace" "$(cat "${dir}/file.txt")"
assert_no_tmp "value with /: no file.txt.tmp is left behind" "${dir}"

dir="$(mktemp -d "${WORK}/dir.XXXXXX")"
in_lib "${dir}" 'rewrite_file missing.txt "s/a/b/"' >/dev/null
assert_ne "missing file: rewrite_file returns non-zero" "0" "$?"
assert_no_tmp "missing file: no missing.txt.tmp is left behind" "${dir}"

# a caller under errexit stops at a failing rewrite_file
dir="$(make_dir "keep me")"
out="$(cd "${dir}" && bash -c "source '${DBFLOW_DIR}/lib.sh'; rewrite_file file.txt 's/keep/drop'; echo after" 2>&1)"
assert_ne "errexit: a failing rewrite_file stops the caller" "after" "$(printf '%s\n' "${out}" | tail -n 1)"
assert_no_tmp "errexit: no file.txt.tmp is left behind" "${dir}"

#########################################
echo
echo "${passes} passed, ${failures} failed"
[[ ${failures} -eq 0 ]]
