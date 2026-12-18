#!/usr/bin/env bash
# Unit tests for the REST questions of the setup.sh wizard (issue #122):
# the wizard asks for the ORDS base URL and the ORDS alias and builds
#   REST_SQL_URL         = <base>/<alias>/dbflow/deploy
#   REST_OAUTH_TOKEN_URL = <base>/<alias>/oauth/token
# The defaults come from an existing apply.env, else the alias defaults to the
# lowercased REST target app schema. No database needed.
#
#   bash tests/unit/rest_url_wizard.test.sh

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


COMMON=( wiz_build_branch=develop wiz_create_changelogs=N wiz_depot_path=_depot
         wiz_stage=develop wiz_sqlcli=sqlplus wiz_logpath=_log wiz_clear_schema_on_init=NO )
REST=( wiz_conn_mode=REST wiz_rest_sql_url=https://example.com/ords/ws/dbflow/deploy
       wiz_rest_app_schema=foo wiz_rest_workspace=ws
       wiz_rest_oauth_token_url=https://example.com/ords/ws/oauth/token wiz_rest_oauth_basic_b64=abc )

# new_rest_project : a SINGLE REST project generated without the wizard,
# prints its path
new_rest_project() {
  local project
  project="$(mktemp -d "${WORK}/project.XXXXXX")"
  ln -s "${DBFLOW_DIR}" "${project}/.dbFlow"
  (cd "${project}" && env -i PATH="${PATH}" HOME="${HOME}" TERM=dumb wiz_project_mode=S \
     "${COMMON[@]}" "${REST[@]}" bash .dbFlow/setup.sh -g foo -w </dev/null >/dev/null 2>&1) \
    || echo "setup.sh -g foo -w failed" >&2
  echo "${project}"
}

# set_apply <project> <name> <value> : sets a line of apply.env
set_apply() {
  local env_file="$1/apply.env"
  sed -i.bak -e "s|^$2=.*|$2=$3|" "${env_file}"
  rm -f "${env_file}.bak"
}

# run_wizard <project> <answer>... : runs the wizard (setup.sh -a), answering
# the questions up to the alias with the given answers (empty = Enter):
# connection mode, workspace, app schema, ORDS base URL, ORDS alias.
# Every later question is answered with Enter. Sets $out and $rc.
# read -p shows no prompt without a terminal, so a default the wizard offers
# is seen by answering Enter and checking what apply.env gets.
run_wizard() {
  local project=$1
  shift
  out="$(cd "${project}" && { printf '%s\n' "$@"; yes ''; } | head -n 60 \
           | env -i PATH="${PATH}" HOME="${HOME}" TERM=dumb bash .dbFlow/setup.sh -a 2>&1)"
  rc=$?
}

#########################################
# base and alias build both URLs
#########################################

project="$(new_rest_project)"
env_file="${project}/apply.env"
run_wizard "${project}" "" "T_WS" "T_APP" "https://oracleapex.com/ords/" "myalias"
assert_eq "base and alias: exits 0" "0" "${rc}"
assert_line "base and alias: REST_SQL_URL" "${env_file}" "REST_SQL_URL=https://oracleapex.com/ords/myalias/dbflow/deploy"
assert_line "base and alias: REST_OAUTH_TOKEN_URL" "${env_file}" "REST_OAUTH_TOKEN_URL=https://oracleapex.com/ords/myalias/oauth/token"
assert_line "base and alias: REST_WORKSPACE" "${env_file}" "REST_WORKSPACE=T_WS"
assert_line "base and alias: REST_APP_SCHEMA" "${env_file}" "REST_APP_SCHEMA=T_APP"

#########################################
# defaults from an existing apply.env
#########################################

project="$(new_rest_project)"
env_file="${project}/apply.env"
set_apply "${project}" REST_SQL_URL '"https://oracleapex.com/ords/die21/dbflow/deploy"'
set_apply "${project}" REST_OAUTH_TOKEN_URL ''
run_wizard "${project}" "" "T_WS" "T_APP" "" ""
assert_line "REST_SQL_URL: same REST_SQL_URL" "${env_file}" "REST_SQL_URL=https://oracleapex.com/ords/die21/dbflow/deploy"
assert_line "REST_SQL_URL: REST_OAUTH_TOKEN_URL with the alias" "${env_file}" "REST_OAUTH_TOKEN_URL=https://oracleapex.com/ords/die21/oauth/token"

project="$(new_rest_project)"
env_file="${project}/apply.env"
set_apply "${project}" REST_SQL_URL ''
set_apply "${project}" REST_OAUTH_TOKEN_URL '"https://oracleapex.com/ords/die21/oauth/token"'
run_wizard "${project}" "" "T_WS" "T_APP" "" ""
assert_line "only REST_OAUTH_TOKEN_URL: REST_SQL_URL" "${env_file}" "REST_SQL_URL=https://oracleapex.com/ords/die21/dbflow/deploy"
assert_line "only REST_OAUTH_TOKEN_URL: same REST_OAUTH_TOKEN_URL" "${env_file}" "REST_OAUTH_TOKEN_URL=https://oracleapex.com/ords/die21/oauth/token"

# An old wizard wrote REST_OAUTH_TOKEN_URL without the alias
# (<base>/oauth/token). Its last path segment is the context root, not an
# alias: the whole stem is the base, the alias the lowercased app schema.
project="$(new_rest_project)"
env_file="${project}/apply.env"
set_apply "${project}" REST_SQL_URL ''
set_apply "${project}" REST_OAUTH_TOKEN_URL '"https://oracleapex.com/ords/oauth/token"'
run_wizard "${project}" "" "T_WS" "T_APP" "" ""
assert_line "REST_OAUTH_TOKEN_URL without alias: REST_SQL_URL" "${env_file}" "REST_SQL_URL=https://oracleapex.com/ords/t_app/dbflow/deploy"
assert_line "REST_OAUTH_TOKEN_URL without alias: REST_OAUTH_TOKEN_URL" "${env_file}" "REST_OAUTH_TOKEN_URL=https://oracleapex.com/ords/t_app/oauth/token"

#########################################
# no URLs yet: the alias defaults to the lowercased app schema
#########################################

project="$(new_rest_project)"
env_file="${project}/apply.env"
set_apply "${project}" REST_SQL_URL ''
set_apply "${project}" REST_OAUTH_TOKEN_URL ''
run_wizard "${project}" "" "T_WS" "T_APP" "https://oracleapex.com/ords" ""
assert_line "no URLs: REST_SQL_URL with the app schema alias" "${env_file}" "REST_SQL_URL=https://oracleapex.com/ords/t_app/dbflow/deploy"
assert_line "no URLs: REST_OAUTH_TOKEN_URL with the app schema alias" "${env_file}" "REST_OAUTH_TOKEN_URL=https://oracleapex.com/ords/t_app/oauth/token"

#########################################
# the non-interactive path takes the full URLs
#########################################

project="$(new_rest_project)"
env_file="${project}/apply.env"
assert_line "without wizard: REST_SQL_URL as given" "${env_file}" "REST_SQL_URL=https://example.com/ords/ws/dbflow/deploy"
assert_line "without wizard: REST_OAUTH_TOKEN_URL as given" "${env_file}" "REST_OAUTH_TOKEN_URL=https://example.com/ords/ws/oauth/token"

echo
echo "${passes} passed, ${failures} failed"
[[ ${failures} -eq 0 ]]
