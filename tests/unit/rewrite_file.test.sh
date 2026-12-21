#!/usr/bin/env bash
# Unit tests for rewriting files in place (issue #98, follow-up to #93):
# `rewrite_file <file> <sed-expr>` in lib.sh replaces the file only when sed
# succeeds and keeps its mode (#134); on failure the file stays as it is, no <file>.tmp is left behind
# and it returns non-zero, so callers under errexit stop. setup.sh rejects
# project, workspace and schema names (also the ./apex folder add_workspace
# takes the schema from) that are not a letter followed by letters, digits
# or _, so /, & or \ never reach a sed replacement.
# Works with GNU (Linux) and BSD (macOS) sed. No database needed.
#
#   bash tests/unit/rewrite_file.test.sh

DBFLOW_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=../lib/common.sh
source "${DBFLOW_DIR}/tests/lib/common.sh"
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

assert_contains() {
  local name=$1 needle=$2 haystack=$3
  if [[ "${haystack}" == *"${needle}"* ]]; then pass "${name}"; else fail "${name}" "expected to find '${needle}' in: ${haystack}"; fi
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

# two expressions joined by ; in one call, as setup.sh does for ^workspace
# and ^app_schema
dir="$(make_dir "^workspace uses ^app_schema
^app_schema in ^workspace")"
in_lib "${dir}" 'rewrite_file file.txt "s/\^workspace/ws1/g;s/\^app_schema/bar/g"' >/dev/null
assert_eq "combined: rewrite_file returns 0" "0" "$?"
assert_eq "combined: both placeholders are replaced" "ws1 uses bar
bar in ws1" "$(cat "${dir}/file.txt")"
assert_no_tmp "combined: no file.txt.tmp is left behind" "${dir}"

# the rewritten file keeps its mode: apply.env (mode 600, #134) gets its
# passwords written back encoded with rewrite_file
dir="$(make_dir "DB_APP_PWD=secret")"
chmod 600 "${dir}/file.txt"
(umask 022; in_lib "${dir}" 'rewrite_file file.txt "s/secret/encoded/"' >/dev/null)
assert_eq "mode 600: rewrite_file keeps the file's mode" "600" \
  "$(file_mode "${dir}/file.txt")"
assert_eq "mode 600: the file holds the rewritten content" "DB_APP_PWD=encoded" "$(cat "${dir}/file.txt")"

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

# the first expression is fine, the second ends early: nothing is written,
# so the file is never half rewritten
dir="$(make_dir "^workspace uses ^app_schema")"
in_lib "${dir}" 'name="a/b"; rewrite_file file.txt "s/\^workspace/ws1/g;s/\^app_schema/${name}/g"' >/dev/null
assert_ne "combined, second fails: rewrite_file returns non-zero" "0" "$?"
assert_eq "combined, second fails: the file stays unchanged" "^workspace uses ^app_schema" "$(cat "${dir}/file.txt")"
assert_no_tmp "combined, second fails: no file.txt.tmp is left behind" "${dir}"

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
# setup.sh: names that go into a sed replacement
#########################################

# Creates a FLEX project named foo with .dbFlow in it, prints its path.
make_flex_project() {
  local project
  project="$(mktemp -d "${WORK}/project.XXXXXX")"
  ln -s "${DBFLOW_DIR}" "${project}/.dbFlow"
  (cd "${project}" && env -i PATH="${PATH}" HOME="${HOME}" TERM=dumb \
    wiz_project_mode=F wiz_db_app_user=foo_depl wiz_build_branch=develop wiz_create_changelogs=N \
    wiz_depot_path=_depot wiz_stage=develop wiz_sqlcli=sqlplus wiz_logpath=_log \
    wiz_clear_schema_on_init=NO wiz_conn_mode=SQLNET wiz_db_tns=localhost:1521/freepdb1 wiz_db_admin_user=sys \
    bash .dbFlow/setup.sh -g foo -w >/dev/null 2>&1 </dev/null)
  echo "${project}"
}

# run_setup <project> <setup args>...: sets $out and $rc
run_setup() {
  local project=$1
  shift
  out="$(cd "${project}" && env -i PATH="${PATH}" HOME="${HOME}" TERM=dumb bash .dbFlow/setup.sh "$@" 2>&1 </dev/null)"
  rc=$?
}

allowed="Use only letters, digits and _, starting with a letter"

for name in 'a/b' 'a&b' 'a\b'; do
  project="$(mktemp -d "${WORK}/project.XXXXXX")"
  ln -s "${DBFLOW_DIR}" "${project}/.dbFlow"
  run_setup "${project}" -g "foo${name}" -w
  assert_ne "-g 'foo${name}': exits non-zero" "0" "${rc}"
  assert_contains "-g 'foo${name}': the message names the project name and the allowed characters" \
    "Invalid project name 'foo${name}'! ${allowed}" "${out}"
  assert_eq "-g 'foo${name}': writes nothing" "" "$(ls "${project}" | grep -v '^\.dbFlow$')"
done

project="$(make_flex_project)"
for name in 'a/b' 'a&b' 'a\b'; do
  run_setup "${project}" -s "bar${name}"
  assert_ne "-s 'bar${name}': exits non-zero" "0" "${rc}"
  assert_contains "-s 'bar${name}': the message names the schema name and the allowed characters" \
    "Invalid schema name 'bar${name}'! ${allowed}" "${out}"

  run_setup "${project}" -p "ws${name}"
  assert_ne "-p 'ws${name}': exits non-zero" "0" "${rc}"
  assert_contains "-p 'ws${name}': the message names the workspace name and the allowed characters" \
    "Invalid workspace name 'ws${name}'! ${allowed}" "${out}"
done
assert_no_tmp "invalid -s and -p names leave no *.tmp behind" "${project}"

# add_workspace takes the schema name from the folder in ./apex
project="$(make_flex_project)"
mkdir "${project}/apex/bar&baz"
run_setup "${project}" -p ws1
assert_ne "-p ws1 with apex folder 'bar&baz': exits non-zero" "0" "${rc}"
assert_contains "-p ws1 with apex folder 'bar&baz': the message names the schema folder and the allowed characters" \
  "Invalid schema name 'bar&baz'! ${allowed}" "${out}"
assert_eq "-p ws1 with apex folder 'bar&baz': creates no workspace files" \
  "" "$(ls "${project}/db/_setup/workspaces" 2>/dev/null | grep -v '^foo$')"
assert_no_tmp "-p ws1 with apex folder 'bar&baz': no *.tmp is left behind" "${project}"

# valid names still work
project="$(make_flex_project)"
mkdir "${project}/apex/bar"
run_setup "${project}" -p ws1
assert_eq "-p ws1 with apex folder bar: exits 0" "0" "${rc}"
assert_eq "-p ws1 with apex folder bar: placeholders are replaced" "" \
  "$(grep -l '\^workspace\|\^app_schema' "${project}/db/_setup/workspaces/ws1/"* 2>/dev/null)"
assert_no_tmp "-p ws1 with apex folder bar: no *.tmp is left behind" "${project}"

# generate: workspace and user scripts have every placeholder replaced
# (FLEX writes no workspace scripts)
for mode in M S; do
  project="$(mktemp -d "${WORK}/project.XXXXXX")"
  ln -s "${DBFLOW_DIR}" "${project}/.dbFlow"
  (cd "${project}" && env -i PATH="${PATH}" HOME="${HOME}" TERM=dumb \
    wiz_project_mode=${mode} wiz_db_app_user=foo_depl wiz_build_branch=develop wiz_create_changelogs=N \
    wiz_depot_path=_depot wiz_stage=develop wiz_sqlcli=sqlplus wiz_logpath=_log \
    wiz_clear_schema_on_init=NO wiz_conn_mode=SQLNET wiz_db_tns=localhost:1521/freepdb1 wiz_db_admin_user=sys \
    bash .dbFlow/setup.sh -g foo -w >/dev/null 2>&1 </dev/null)
  assert_eq "-g foo in mode ${mode}: writes the workspace script" "yes" \
    "$([[ -f "${project}/db/_setup/workspaces/foo/create_00_workspace.sql" ]] && echo yes)"
  assert_eq "-g foo in mode ${mode}: workspace and user scripts have no placeholders left" "" \
    "$(grep -l '\^workspace\|\^app_schema\|\^schema_name\|\^wiz_db_app_user' "${project}/db/_setup/workspaces/foo/"* "${project}/db/_setup/users/"* 2>/dev/null)"
  assert_no_tmp "-g foo in mode ${mode}: no *.tmp is left behind" "${project}"
done

#########################################
echo
echo "${passes} passed, ${failures} failed"
[[ ${failures} -eq 0 ]]
