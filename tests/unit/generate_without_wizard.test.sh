#!/usr/bin/env bash
# Unit tests for generating a project without the wizard (issue #55):
# `setup.sh -g <name> -w` reads every answer from the wiz_* environment
# variables. The name given with -g is the project name, -e creates only the
# environment files, and every failure exits non-zero.
# No database needed.
#
#   bash tests/unit/generate_without_wizard.test.sh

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

# assert_paths <name> <project> <path>... : every path exists in the project
assert_paths() {
  local name=$1 project=$2 path missing=()
  shift 2
  for path in "$@"; do [[ -e "${project}/${path}" ]] || missing+=( "${path}" ); done
  if [[ ${#missing[@]} -eq 0 ]]; then pass "${name}"; else fail "${name}" "missing: ${missing[*]}"; fi
}

# assert_no_paths <name> <project> <path>... : no path exists in the project
assert_no_paths() {
  local name=$1 project=$2 path found=()
  shift 2
  for path in "$@"; do [[ -e "${project}/${path}" ]] && found+=( "${path}" ); done
  if [[ ${#found[@]} -eq 0 ]]; then pass "${name}"; else fail "${name}" "unexpected: ${found[*]}"; fi
}

# assert_line <name> <file> <line> : the file has exactly this line
assert_line() {
  local name=$1 file=$2 line=$3
  if [[ -f "${file}" ]] && grep -qxF -- "${line}" "${file}"; then pass "${name}"; else fail "${name}" "no line '${line}' in ${file}"; fi
}

# Creates an empty project dir with .dbFlow in it, prints its path.
make_project() {
  local project
  project="$(mktemp -d "${WORK}/project.XXXXXX")"
  ln -s "${DBFLOW_DIR}" "${project}/.dbFlow"
  echo "${project}"
}

# The wiz_* variables every generate needs, per connection mode
REQUIRED_COMMON=( wiz_build_branch=develop wiz_create_changelogs=N wiz_depot_path=_depot
                  wiz_stage=develop wiz_sqlcli=sqlplus wiz_logpath=_log wiz_clear_schema_on_init=NO )
REQUIRED_SQLNET=( wiz_conn_mode=SQLNET wiz_db_tns=localhost:1521/freepdb1 wiz_db_admin_user=sys )
REQUIRED_REST=( wiz_conn_mode=REST wiz_rest_sql_url=https://example.com/ords/ws/dbflow/deploy
                wiz_rest_app_schema=foo wiz_rest_workspace=ws
                wiz_rest_oauth_token_url=https://example.com/ords/oauth/token wiz_rest_oauth_basic_b64=abc )

# run_setup <project> <var=value>... -- <setup args>...
# Runs setup.sh in the project with a clean environment: only PATH, HOME and
# the given variables. Sets $out and $rc.
run_setup() {
  local project=$1 vars=()
  shift
  while [[ $# -gt 0 && $1 != "--" ]]; do vars+=( "$1" ); shift; done
  shift
  out="$(cd "${project}" && env -i PATH="${PATH}" HOME="${HOME}" TERM=dumb "${vars[@]}" \
           bash .dbFlow/setup.sh "$@" 2>&1 </dev/null)"
  rc=$?
}

#########################################
# full tree without the wizard
#########################################

project="$(make_project)"
run_setup "${project}" wiz_project_mode=S wiz_db_app_user=foo_user "${REQUIRED_COMMON[@]}" "${REQUIRED_SQLNET[@]}" -- -g foo -w
assert_eq "SINGLE x SQLNET: -g foo -w exits 0" "0" "${rc}"
assert_paths "SINGLE x SQLNET: -g foo -w creates the full tree" "${project}" \
  build.env apply.env .gitignore _depot apex rest static reports .hooks/pre \
  db/foo/sources/packages db/foo/tables db/_setup/users/00_create_foo_user.sql \
  db/_setup/workspaces/foo/create_00_workspace.sql db/_setup/acls
assert_line "SINGLE x SQLNET: build.env names project foo" "${project}/build.env" "PROJECT=foo"
assert_line "SINGLE x SQLNET: build.env is SINGLE" "${project}/build.env" "PROJECT_MODE=SINGLE"
assert_line "SINGLE x SQLNET: apply.env has the connection" "${project}/apply.env" "DB_TNS=localhost:1521/freepdb1"

project="$(make_project)"
run_setup "${project}" wiz_project_mode=M wiz_db_app_user=foo_depl "${REQUIRED_COMMON[@]}" "${REQUIRED_SQLNET[@]}" -- -g foo -w
assert_eq "MULTI x SQLNET: -g foo -w exits 0" "0" "${rc}"
assert_paths "MULTI x SQLNET: -g foo -w creates the full tree" "${project}" \
  build.env apply.env _depot apex rest static reports .hooks/pre \
  db/foo_data/tables db/foo_logic/sources/packages db/foo_app/views \
  db/_setup/users/00_create_foo_depl.sql db/_setup/users/01_create_foo_data.sql \
  db/_setup/users/02_create_foo_logic.sql db/_setup/users/03_create_foo_app.sql \
  db/_setup/workspaces/foo/create_00_workspace.sql
assert_line "MULTI x SQLNET: build.env is MULTI" "${project}/build.env" "PROJECT_MODE=MULTI"
assert_line "MULTI x SQLNET: build.env has the data schema" "${project}/build.env" "DATA_SCHEMA=foo_data"

project="$(make_project)"
run_setup "${project}" wiz_project_mode=F wiz_db_app_user=foo_depl "${REQUIRED_COMMON[@]}" "${REQUIRED_SQLNET[@]}" -- -g foo -w
assert_eq "FLEX x SQLNET: -g foo -w exits 0" "0" "${rc}"
assert_paths "FLEX x SQLNET: -g foo -w creates the full tree" "${project}" \
  build.env apply.env _depot apex rest static reports .hooks/pre \
  db/foo_app/tables db/_setup/users/00_create_foo_depl.sql db/_setup/acls
assert_line "FLEX x SQLNET: build.env is FLEX" "${project}/build.env" "PROJECT_MODE=FLEX"

project="$(make_project)"
run_setup "${project}" wiz_project_mode=S "${REQUIRED_COMMON[@]}" "${REQUIRED_REST[@]}" -- -g foo -w
assert_eq "SINGLE x REST: -g foo -w exits 0" "0" "${rc}"
assert_paths "SINGLE x REST: -g foo -w creates the full tree" "${project}" \
  build.env apply.env _depot apex rest static reports .hooks/pre \
  db/foo/sources/packages db/_setup/rest_compile/install.sql db/_setup/rest_compile/readme.md
assert_line "SINGLE x REST: apply.env is REST" "${project}/apply.env" "CONN_MODE=REST"
assert_line "SINGLE x REST: apply.env has the REST url" "${project}/apply.env" "REST_SQL_URL=https://example.com/ords/ws/dbflow/deploy"

project="$(make_project)"
run_setup "${project}" wiz_project_mode=multi wiz_db_app_user=foo_depl "${REQUIRED_COMMON[@]}" "${REQUIRED_SQLNET[@]}" -- -g foo -w
assert_eq "wiz_project_mode takes the full word too (multi)" "0" "${rc}"
assert_paths "wiz_project_mode=multi creates the MULTI tree" "${project}" db/foo_data/tables db/foo_app/tables

project="$(make_project)"
sqlnet_without_conn_mode=( "${REQUIRED_SQLNET[@]:1}" )
run_setup "${project}" wiz_project_mode=S wiz_db_app_user=foo "${REQUIRED_COMMON[@]}" "${sqlnet_without_conn_mode[@]}" -- -g foo -w
assert_eq "wiz_conn_mode defaults to SQLNET" "0" "${rc}"
assert_line "wiz_conn_mode defaults to SQLNET in apply.env" "${project}/apply.env" "CONN_MODE=SQLNET"

project="$(make_project)"
common_with_changelogs=( "${REQUIRED_COMMON[@]/wiz_create_changelogs=N/wiz_create_changelogs=Y}" )
run_setup "${project}" wiz_project_mode=M wiz_db_app_user=foo_depl "${common_with_changelogs[@]}" "${REQUIRED_SQLNET[@]}" -- -g foo -w
assert_eq "wiz_create_changelogs=Y without wiz_chl_schema exits 0" "0" "${rc}"
assert_line "wiz_chl_schema defaults to <name>_app in MULTI" "${project}/build.env" "CHANGELOG_SCHEMA=foo_app"
assert_paths "wiz_create_changelogs=Y copies the changelog template" "${project}" reports/changelog/template.sql

project="$(make_project)"
run_setup "${project}" wiz_project_mode=S wiz_db_app_user=foo "${common_with_changelogs[@]}" "${REQUIRED_SQLNET[@]}" -- -g foo -w
assert_line "wiz_chl_schema defaults to <name> in SINGLE" "${project}/build.env" "CHANGELOG_SCHEMA=foo"

project="$(make_project)"
run_setup "${project}" wiz_project_mode=F wiz_chl_schema=other wiz_db_app_user=foo_depl "${common_with_changelogs[@]}" "${REQUIRED_SQLNET[@]}" -- -g foo -w
assert_line "a given wiz_chl_schema is kept" "${project}/build.env" "CHANGELOG_SCHEMA=other"

#########################################
# the variables dbFlux 5.7.1 sends (issue #148)
#########################################

# Exactly the env of GenerateDPFlowProjectProvider.ts at dbFlux tag v5.7.1:
# modes and flags as their first letter, no wiz_conn_mode and no
# wiz_clear_schema_on_init.
DBFLUX_571=( wiz_project_name=foo wiz_build_branch=build wiz_create_changelogs=Y wiz_chl_schema=foo_app
             wiz_db_tns=localhost:1521/freepdb1 wiz_db_admin_user=sys wiz_db_admin_pwd=admin_pwd
             wiz_db_app_user=foo_depl wiz_db_app_pwd=app_pwd wiz_depot_path=_depot wiz_stage=develop
             wiz_sqlcli=sqlplus wiz_with_tools=Y wiz_apex_ids=100,200 wiz_rest_modules=api
             wiz_logpath=_log env_only=NO )

for mode in SINGLE MULTI FLEX; do
  project="$(make_project)"
  run_setup "${project}" "wiz_project_mode=${mode:0:1}" "${DBFLUX_571[@]}" -- -g foo -w
  assert_eq "dbFlux 5.7.1 x ${mode}: exits 0" "0" "${rc}"
  assert_line "dbFlux 5.7.1 x ${mode}: build.env has the mode" "${project}/build.env" "PROJECT_MODE=${mode}"
  assert_line "dbFlux 5.7.1 x ${mode}: apply.env is SQLNET" "${project}/apply.env" "CONN_MODE=SQLNET"
  assert_line "dbFlux 5.7.1 x ${mode}: schema clearing is off" "${project}/apply.env" "CLEAR_SCHEMA_ON_INIT=NO"
  summary="$(grep 'Clear schema on init:' <<< "${out}")"
  if [[ ${summary} == *NO* ]]; then pass "dbFlux 5.7.1 x ${mode}: the summary shows NO"
  else fail "dbFlux 5.7.1 x ${mode}: the summary shows NO" "got '${summary}'"; fi
done

project="$(make_project)"
run_setup "${project}" wiz_project_mode=S wiz_clear_schema_on_init=YES "${DBFLUX_571[@]}" -- -g foo -w
assert_line "an explicit wiz_clear_schema_on_init=YES wins over the default" "${project}/apply.env" "CLEAR_SCHEMA_ON_INIT=YES"

project="$(make_project)"
run_setup "${project}" wiz_project_mode=S wiz_clear_schema_on_init= "${DBFLUX_571[@]}" -- -g foo -w
assert_line "an empty wiz_clear_schema_on_init takes the default" "${project}/apply.env" "CLEAR_SCHEMA_ON_INIT=NO"

# the dbFlux 5.7.1 wizard offers "sqlcl", but the executable of SQLcl is "sql"
DBFLUX_571_SQLCL=( "${DBFLUX_571[@]/wiz_sqlcli=sqlplus/wiz_sqlcli=sqlcl}" )
project="$(make_project)"
run_setup "${project}" wiz_project_mode=S "${DBFLUX_571_SQLCL[@]}" -- -g foo -w
assert_eq "wiz_sqlcli=sqlcl: -g -w exits 0" "0" "${rc}"
assert_line "wiz_sqlcli=sqlcl: -g -w writes SQLCLI=sql" "${project}/apply.env" "SQLCLI=sql"
run_setup "${project}" "${DBFLUX_571_SQLCL[@]/wiz_sqlcli=sqlcl/wiz_sqlcli=SQLcl}" -- -a -w
assert_line "wiz_sqlcli=SQLcl: -a -w writes SQLCLI=sql" "${project}/apply.env" "SQLCLI=sql"
run_setup "${project}" "${DBFLUX_571_SQLCL[@]/wiz_sqlcli=sqlcl/wiz_sqlcli=/opt/sqlcl/bin/sql}" -- -a -w
assert_line "wiz_sqlcli with a path is written as it is" "${project}/apply.env" "SQLCLI=/opt/sqlcl/bin/sql"

#########################################
# -e: environment files only
#########################################

project="$(make_project)"
run_setup "${project}" wiz_project_mode=S wiz_db_app_user=foo "${REQUIRED_COMMON[@]}" "${REQUIRED_SQLNET[@]}" -- -g foo -w -e
assert_eq "-g foo -w -e exits 0" "0" "${rc}"
assert_paths "-g foo -w -e creates the environment files" "${project}" build.env apply.env
assert_no_paths "-g foo -w -e creates no project tree" "${project}" \
  db apex rest static reports .hooks _depot
assert_line "-g foo -w -e: build.env names project foo" "${project}/build.env" "PROJECT=foo"

project="$(make_project)"
run_setup "${project}" env_only=NO wiz_project_mode=S wiz_db_app_user=foo "${REQUIRED_COMMON[@]}" "${REQUIRED_SQLNET[@]}" -- -g foo -w --envonly
assert_eq "--envonly wins over an exported env_only=NO" "0" "${rc}"
assert_no_paths "--envonly wins over an exported env_only=NO: no project tree" "${project}" db apex

project="$(make_project)"
run_setup "${project}" env_only=YES wiz_project_mode=S wiz_db_app_user=foo "${REQUIRED_COMMON[@]}" "${REQUIRED_SQLNET[@]}" -- -g foo -w
assert_eq "without -e an exported env_only=YES is ignored" "0" "${rc}"
assert_paths "without -e an exported env_only=YES is ignored: full tree" "${project}" db/foo/tables apex

#########################################
# the -g name wins over wiz_project_name
#########################################

project="$(make_project)"
run_setup "${project}" wiz_project_name=bar wiz_project_mode=S wiz_db_app_user=foo "${REQUIRED_COMMON[@]}" "${REQUIRED_SQLNET[@]}" -- -g foo -w
assert_eq "-g foo with wiz_project_name=bar exits 0" "0" "${rc}"
assert_line "-g foo wins over wiz_project_name=bar in build.env" "${project}/build.env" "PROJECT=foo"
assert_paths "-g foo wins over wiz_project_name=bar in the tree" "${project}" db/foo/tables db/_setup/workspaces/foo
assert_no_paths "-g foo with wiz_project_name=bar creates nothing named bar" "${project}" db/bar db/_setup/workspaces/bar

#########################################
# failures exit non-zero
#########################################

# every required variable, left out one at a time, fails before anything is written
sqlnet_all=( wiz_project_mode=S wiz_db_app_user=foo "${REQUIRED_COMMON[@]}" "${REQUIRED_SQLNET[@]}" )
for missing in wiz_project_mode wiz_build_branch wiz_create_changelogs wiz_depot_path \
               wiz_stage wiz_sqlcli wiz_logpath \
               wiz_db_tns wiz_db_app_user wiz_db_admin_user; do
  vars=()
  for v in "${sqlnet_all[@]}"; do [[ ${v%%=*} == "${missing}" ]] || vars+=( "${v}" ); done
  project="$(make_project)"
  run_setup "${project}" "${vars[@]}" -- -g foo -w
  assert_ne "SQLNET without ${missing} exits non-zero" "0" "${rc}"
  assert_no_paths "SQLNET without ${missing} writes nothing" "${project}" build.env apply.env db
done

rest_all=( wiz_project_mode=S "${REQUIRED_COMMON[@]}" "${REQUIRED_REST[@]}" )
for missing in wiz_rest_sql_url wiz_rest_app_schema wiz_rest_workspace wiz_rest_oauth_token_url wiz_rest_oauth_basic_b64; do
  vars=()
  for v in "${rest_all[@]}"; do [[ ${v%%=*} == "${missing}" ]] || vars+=( "${v}" ); done
  project="$(make_project)"
  run_setup "${project}" "${vars[@]}" -- -g foo -w
  assert_ne "REST without ${missing} exits non-zero" "0" "${rc}"
  assert_no_paths "REST without ${missing} writes nothing" "${project}" build.env apply.env db
done

project="$(make_project)"
run_setup "${project}" wiz_project_mode=X wiz_db_app_user=foo "${REQUIRED_COMMON[@]}" "${REQUIRED_SQLNET[@]}" -- -g foo -w
assert_ne "an unknown wiz_project_mode exits non-zero" "0" "${rc}"
assert_no_paths "an unknown wiz_project_mode writes nothing" "${project}" build.env apply.env db

# required means a value: an empty wiz_project_mode does not fall back to SINGLE
project="$(make_project)"
run_setup "${project}" wiz_project_mode= wiz_db_app_user=foo "${REQUIRED_COMMON[@]}" "${REQUIRED_SQLNET[@]}" -- -g foo -w
assert_ne "an empty wiz_project_mode exits non-zero" "0" "${rc}"
assert_no_paths "an empty wiz_project_mode writes nothing" "${project}" build.env apply.env db

project="$(make_project)"
run_setup "${project}" wiz_project_mode= wiz_db_app_user=foo "${REQUIRED_COMMON[@]}" "${REQUIRED_SQLNET[@]}" -- -g foo -w -e
assert_ne "an empty wiz_project_mode with -e exits non-zero" "0" "${rc}"
assert_no_paths "an empty wiz_project_mode with -e writes nothing" "${project}" build.env apply.env

project="$(make_project)"
run_setup "${project}" wiz_project_mode=X wiz_db_app_user=foo "${REQUIRED_COMMON[@]}" "${REQUIRED_SQLNET[@]}" -- -g foo -w -e
assert_ne "an unknown wiz_project_mode with -e exits non-zero" "0" "${rc}"
assert_no_paths "an unknown wiz_project_mode with -e writes nothing" "${project}" build.env apply.env

project="$(make_project)"
run_setup "${project}" wiz_conn_mode=HTTP wiz_project_mode=S wiz_db_app_user=foo "${REQUIRED_COMMON[@]}" \
  wiz_db_tns=x wiz_db_admin_user=sys -- -g foo -w
assert_ne "an unknown wiz_conn_mode exits non-zero" "0" "${rc}"
assert_no_paths "an unknown wiz_conn_mode writes nothing" "${project}" build.env apply.env db

# -a -w writes apply.env alone and validates on its own
project="$(make_project)"
run_setup "${project}" wiz_project_mode=M wiz_db_app_user=foo_depl "${REQUIRED_COMMON[@]}" "${REQUIRED_SQLNET[@]}" -- -g foo -w -e
rm -f "${project}/apply.env"
run_setup "${project}" wiz_conn_mode=HTTP "${REQUIRED_COMMON[@]}" wiz_db_tns=x wiz_db_admin_user=sys wiz_db_app_user=foo_depl -- -a -w
assert_ne "-a -w with an unknown wiz_conn_mode exits non-zero" "0" "${rc}"
assert_no_paths "-a -w with an unknown wiz_conn_mode writes no apply.env" "${project}" apply.env
run_setup "${project}" "${REQUIRED_COMMON[@]}" "${REQUIRED_REST[@]}" -- -a -w
assert_ne "-a -w with REST in a MULTI project exits non-zero" "0" "${rc}"
assert_no_paths "-a -w with REST in a MULTI project writes no apply.env" "${project}" apply.env
run_setup "${project}" "${REQUIRED_COMMON[@]}" "${REQUIRED_SQLNET[@]}" wiz_db_app_user=foo_depl -- -a -w
assert_eq "-a -w with valid wiz_* exits 0" "0" "${rc}"
assert_line "-a -w writes apply.env" "${project}/apply.env" "DB_TNS=localhost:1521/freepdb1"

project="$(make_project)"
run_setup "${project}" wiz_project_mode=M "${REQUIRED_COMMON[@]}" "${REQUIRED_REST[@]}" -- -g foo -w
assert_ne "REST with MULTI exits non-zero" "0" "${rc}"
assert_no_paths "REST with MULTI writes nothing" "${project}" build.env apply.env db

project="$(make_project)"
run_setup "${project}" wiz_project_mode=S wiz_db_app_user=foo "${REQUIRED_COMMON[@]}" "${REQUIRED_SQLNET[@]}" -- -g 1foo -w
assert_ne "an invalid project name exits non-zero" "0" "${rc}"
assert_no_paths "an invalid project name writes nothing" "${project}" build.env db

#########################################
echo
echo "${passes} passed, ${failures} failed"
[[ ${failures} -eq 0 ]]
