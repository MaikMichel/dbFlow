#!/usr/bin/env bash
# Unit tests for issue #64: re-running the setup.sh wizard in a project with
# apex/f* folders and accepting every default writes no APP_ID_MAP, so
# APP_OFFSET stays in effect. An APP_ID_MAP already in apply.env is offered
# as the default and kept.
# No database needed.
#
#   bash tests/unit/app_id_map_default.test.sh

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

# assert_line <name> <file> <line> : the file has exactly this line
assert_line() {
  local name=$1 file=$2 line=$3
  if [[ -f "${file}" ]] && grep -qxF -- "${line}" "${file}"; then pass "${name}"; else fail "${name}" "no line '${line}' in ${file}"; fi
}

# assert_no_match <name> <file> <regex> : no line of the file matches
assert_no_match() {
  local name=$1 file=$2 regex=$3
  if [[ -f "${file}" ]] && ! grep -qE -- "${regex}" "${file}"; then pass "${name}"; else fail "${name}" "unexpected '${regex}' in ${file}: $(grep -E -- "${regex}" "${file}" 2>/dev/null)"; fi
}

# The wiz_* answers setup.sh -a -w reads instead of asking
WIZ_APPLY=( wiz_conn_mode=SQLNET wiz_db_tns=localhost:1521/freepdb1 wiz_db_admin_user=sys
            wiz_db_app_user=foo_user wiz_depot_path=_depot wiz_stage=develop wiz_sqlcli=sqlplus
            wiz_logpath=_log wiz_clear_schema_on_init=NO )

# set_apply_line <project> <sed pattern> <line> : replaces the apply.env line
# matching the pattern with the given line
set_apply_line() {
  local project=$1 pattern=$2 line=$3
  sed -i.bak "s|${pattern}.*|${line}|" "${project}/apply.env" && rm -f "${project}/apply.env.bak"
}

# Generates a SINGLE x SQLNET project foo with apex/f100 and apex/f200 and
# APP_OFFSET=1000 in apply.env, prints its path.
make_project() {
  local project
  project="$(mktemp -d "${WORK}/project.XXXXXX")"
  ln -s "${DBFLOW_DIR}" "${project}/.dbFlow"
  (cd "${project}" && env -i PATH="${PATH}" HOME="${HOME}" TERM=dumb "${WIZ_APPLY[@]}" \
     wiz_project_mode=S wiz_build_branch=develop wiz_create_changelogs=N \
     bash .dbFlow/setup.sh -g foo -w >/dev/null 2>&1 </dev/null)
  mkdir -p "${project}/apex/f100" "${project}/apex/f200"
  set_apply_line "${project}" '^APP_OFFSET=' 'APP_OFFSET=1000'
  echo "${project}"
}

# rerun_wizard <project> <var=value>... -- <setup args>... : re-runs setup.sh
# in the project with only the given variables and accepts every default
# (blank answers). Sets $out and $rc.
rerun_wizard() {
  local project=$1 vars=()
  shift
  while [[ $# -gt 0 && $1 != "--" ]]; do vars+=( "$1" ); shift; done
  shift
  out="$(cd "${project}" && yes "" | env -i PATH="${PATH}" HOME="${HOME}" TERM=dumb "${vars[@]}" \
           bash .dbFlow/setup.sh "$@" 2>&1)"
  rc=$?
}

#########################################
# apex/f* folders are no default map
#########################################

project="$(make_project)"
assert_line "setup: project starts with APP_OFFSET=1000" "${project}/apply.env" "APP_OFFSET=1000"

rerun_wizard "${project}" -- -a
assert_eq "wizard -a, all defaults: exits 0" "0" "${rc}"
assert_no_match "wizard -a, all defaults: no APP_ID_MAP from apex/f* folders" "${project}/apply.env" '^APP_ID_MAP='
assert_line "wizard -a, all defaults: example comment written" "${project}/apply.env" '# APP_ID_MAP="1111:12120,2222:22220"'

project="$(make_project)"
rerun_wizard "${project}" "${WIZ_APPLY[@]}" -- -a -w
assert_eq "-a -w: exits 0" "0" "${rc}"
assert_no_match "-a -w: no APP_ID_MAP from apex/f* folders" "${project}/apply.env" '^APP_ID_MAP='
assert_line "-a -w: example comment written" "${project}/apply.env" '# APP_ID_MAP="1111:12120,2222:22220"'

#########################################
# an existing APP_ID_MAP is the default
#########################################

project="$(make_project)"
set_apply_line "${project}" '^# APP_ID_MAP=' 'APP_ID_MAP="100:12100"'
assert_line "setup: project has APP_ID_MAP" "${project}/apply.env" 'APP_ID_MAP="100:12100"'

rerun_wizard "${project}" -- -a
assert_eq "wizard -a, existing map: exits 0" "0" "${rc}"
assert_line "wizard -a, existing map: kept" "${project}/apply.env" 'APP_ID_MAP="100:12100"'

project="$(make_project)"
set_apply_line "${project}" '^# APP_ID_MAP=' 'APP_ID_MAP="100:12100"'
rerun_wizard "${project}" "${WIZ_APPLY[@]}" -- -a -w
assert_eq "-a -w, existing map: exits 0" "0" "${rc}"
assert_line "-a -w, existing map: kept" "${project}/apply.env" 'APP_ID_MAP="100:12100"'

echo
echo "${passes} passed, ${failures} failed"
[[ ${failures} -eq 0 ]]
