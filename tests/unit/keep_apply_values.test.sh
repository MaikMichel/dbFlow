#!/usr/bin/env bash
# Unit tests for regenerating apply.env (issue #110): re-running `setup.sh -a`
# (with or without -w) keeps every value the wizard does not ask for
# (APP_OFFSET, TEAMS_WEBHOOK_URL, REST_PROXY, REST_CLIENT_TOKEN, VAR_LIST) and
# the user's own variables. A new project gets the defaults.
# No database needed.
#
#   bash tests/unit/keep_apply_values.test.sh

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
  if [[ -f "${file}" ]] && ! grep -qE -- "${regex}" "${file}"; then pass "${name}"; else fail "${name}" "a line matches '${regex}' in ${file}"; fi
}

# value_of <file> <name> : the value <name> has after sourcing the file
value_of() {
  env -i bash -c 'source "$1" >/dev/null 2>&1; printf "%s" "${!2}"' _ "$1" "$2"
}

COMMON=( wiz_build_branch=develop wiz_create_changelogs=N wiz_depot_path=_depot
         wiz_stage=develop wiz_sqlcli=sqlplus wiz_logpath=_log wiz_clear_schema_on_init=NO )
SQLNET=( wiz_conn_mode=SQLNET wiz_db_tns=localhost:1521/freepdb1 wiz_db_admin_user=sys wiz_db_app_user=foo )
REST=( wiz_conn_mode=REST wiz_rest_sql_url=https://example.com/ords/ws/dbflow/deploy
       wiz_rest_app_schema=foo wiz_rest_workspace=ws
       wiz_rest_oauth_token_url=https://example.com/ords/oauth/token wiz_rest_oauth_basic_b64=abc )

# run_setup <project> <var=value>... -- <setup args>...
# Runs setup.sh in the project with a clean environment: only PATH, HOME and
# the given variables, no terminal. Every wizard question is answered with
# Enter, which takes its default. Sets $out and $rc.
run_setup() {
  local project=$1 vars=()
  shift
  while [[ $# -gt 0 && $1 != "--" ]]; do vars+=( "$1" ); shift; done
  shift
  out="$(cd "${project}" && yes '' | head -n 50 | env -i PATH="${PATH}" HOME="${HOME}" TERM=dumb "${vars[@]}" \
           bash .dbFlow/setup.sh "$@" 2>&1)"
  rc=$?
}

# new_project <conn_mode> : a generated SINGLE project, prints its path
new_project() {
  local project conn=$1
  project="$(mktemp -d "${WORK}/project.XXXXXX")"
  ln -s "${DBFLOW_DIR}" "${project}/.dbFlow"
  if [[ ${conn} == "REST" ]]; then
    run_setup "${project}" wiz_project_mode=S "${COMMON[@]}" "${REST[@]}" -- -g foo -w
  else
    run_setup "${project}" wiz_project_mode=S "${COMMON[@]}" "${SQLNET[@]}" -- -g foo -w
  fi
  [[ ${rc} -eq 0 ]] || echo "setup.sh -g foo -w failed: ${out}" >&2
  echo "${project}"
}

# customize <project> : sets custom values in apply.env, the way a user does
customize() {
  local env_file="$1/apply.env"
  sed -i.bak -e 's/^APP_OFFSET=.*/APP_OFFSET=1000/' \
             -e 's|^TEAMS_WEBHOOK_URL=.*|TEAMS_WEBHOOK_URL="https://hook.example.com/x?a=1\&b=c d"|' \
             -e 's/^# VAR_LIST=.*/VAR_LIST="LOG_PATH:MY_HOOK_VAR"/' \
             -e 's/^REST_PROXY=.*/REST_PROXY=http:\/\/proxy.example.com:8080/' \
             -e 's/^# REST_CLIENT_TOKEN=.*/REST_CLIENT_TOKEN=0123abcd/' "${env_file}"
  rm -f "${env_file}.bak"
  cat >> "${env_file}" <<'EOF'

# my own hook settings
MY_HOOK_VAR=a
export MY_OTHER_VAR='x y'
  MY_INDENTED="${MY_HOOK_VAR}/x" # my comment
MY_ARRAY=( a "b c" )
EOF
}

#########################################
# a new project gets the defaults
#########################################

project="$(new_project SQLNET)"
env_file="${project}/apply.env"
assert_line "new project: APP_OFFSET=0" "${env_file}" "APP_OFFSET=0"
assert_line "new project: empty TEAMS_WEBHOOK_URL" "${env_file}" "TEAMS_WEBHOOK_URL="
assert_line "new project: VAR_LIST is a comment" "${env_file}" '# VAR_LIST="LOG_PATH:STAGE:DEPOT_PATH"'
assert_no_match "new project: nothing kept" "${env_file}" "^# Kept from the previous apply.env"

project="$(new_project REST)"
env_file="${project}/apply.env"
assert_line "new REST project: empty REST_PROXY" "${env_file}" "REST_PROXY="
assert_line "new REST project: REST_CLIENT_TOKEN is a comment" "${env_file}" \
  "# REST_CLIENT_TOKEN=  # set to the value printed once by the rest_compile install script (exec rest_compile.rotate_client_token for a new one)"

project="$(mktemp -d "${WORK}/project.XXXXXX")"
ln -s "${DBFLOW_DIR}" "${project}/.dbFlow"
run_setup "${project}" wiz_project_mode=S wiz_app_offset=500 "${COMMON[@]}" "${SQLNET[@]}" -- -g foo -w
assert_line "new project: wiz_app_offset sets APP_OFFSET" "${project}/apply.env" "APP_OFFSET=500"

#########################################
# re-running setup.sh -a keeps the values
#########################################

for variant in "-a -w" "-a"; do
  project="$(new_project SQLNET)"
  env_file="${project}/apply.env"
  customize "${project}"
  hook_url="$(value_of "${env_file}" TEAMS_WEBHOOK_URL)"

  # shellcheck disable=SC2086
  run_setup "${project}" "${COMMON[@]}" "${SQLNET[@]}" -- ${variant}
  assert_eq "SQLNET ${variant}: exits 0" "0" "${rc}"
  assert_line "SQLNET ${variant}: keeps APP_OFFSET" "${env_file}" "APP_OFFSET=1000"
  assert_eq "SQLNET ${variant}: keeps TEAMS_WEBHOOK_URL" "${hook_url}" "$(value_of "${env_file}" TEAMS_WEBHOOK_URL)"
  assert_line "SQLNET ${variant}: keeps VAR_LIST as an assignment" "${env_file}" "VAR_LIST=LOG_PATH:MY_HOOK_VAR"
  assert_line "SQLNET ${variant}: names the kept lines" "${env_file}" "# Kept from the previous apply.env"
  assert_line "SQLNET ${variant}: keeps an own variable" "${env_file}" "MY_HOOK_VAR=a"
  assert_line "SQLNET ${variant}: keeps an own export as it is" "${env_file}" "export MY_OTHER_VAR='x y'"
  assert_line "SQLNET ${variant}: keeps an indented own variable with its comment as it is" "${env_file}" \
    '  MY_INDENTED="${MY_HOOK_VAR}/x" # my comment'
  assert_line "SQLNET ${variant}: keeps an own array as it is" "${env_file}" 'MY_ARRAY=( a "b c" )'
  assert_no_match "SQLNET ${variant}: leaves out own comments" "${env_file}" "^# my own hook settings"

  # a second run changes nothing
  cp "${env_file}" "${WORK}/before"
  # shellcheck disable=SC2086
  run_setup "${project}" "${COMMON[@]}" "${SQLNET[@]}" -- ${variant}
  assert_eq "SQLNET ${variant}: a second run gives the same apply.env" "" "$(diff "${WORK}/before" "${env_file}")"
done

#########################################
# an apply.env with more than assignments (docs/adr/0008)
#########################################

project="$(new_project SQLNET)"
env_file="${project}/apply.env"
printf 'MY_MULTI="first\nsecond"\n' >> "${env_file}"
cp "${env_file}" "${WORK}/before"
run_setup "${project}" "${COMMON[@]}" "${SQLNET[@]}" -- -a -w
assert_eq "a value spanning several lines stops setup.sh -a" "1" "${rc}"
assert_eq "a value spanning several lines: apply.env stays as it is" "" "$(diff "${WORK}/before" "${env_file}")"

#########################################
# wiz_app_offset and the environment
#########################################

project="$(new_project SQLNET)"
env_file="${project}/apply.env"
customize "${project}"
run_setup "${project}" wiz_app_offset=2000 "${COMMON[@]}" "${SQLNET[@]}" -- -a -w
assert_line "wiz_app_offset wins over the previous APP_OFFSET" "${env_file}" "APP_OFFSET=2000"

project="$(new_project SQLNET)"
env_file="${project}/apply.env"
customize "${project}"
run_setup "${project}" APP_OFFSET=7 MY_HOOK_VAR=b "${COMMON[@]}" "${SQLNET[@]}" -- -a -w
assert_line "an environment override of APP_OFFSET is written" "${env_file}" "APP_OFFSET=7"
assert_line "an own variable is kept as in the file, not from the environment" "${env_file}" "MY_HOOK_VAR=a"

#########################################
# wiz_clear_schema_on_init left out (issue #148)
#########################################

common_without_clearing=()
for v in "${COMMON[@]}"; do [[ ${v%%=*} == "wiz_clear_schema_on_init" ]] || common_without_clearing+=( "${v}" ); done

project="$(new_project SQLNET)"
env_file="${project}/apply.env"
run_setup "${project}" "${common_without_clearing[@]}" "${SQLNET[@]}" -- -a -w
assert_eq "without wiz_clear_schema_on_init: exits 0" "0" "${rc}"
assert_line "without wiz_clear_schema_on_init: keeps CLEAR_SCHEMA_ON_INIT=NO" "${env_file}" "CLEAR_SCHEMA_ON_INIT=NO"

run_setup "${project}" wiz_clear_schema_on_init=YES "${common_without_clearing[@]}" "${SQLNET[@]}" -- -a -w
run_setup "${project}" "${common_without_clearing[@]}" "${SQLNET[@]}" -- -a -w
assert_line "without wiz_clear_schema_on_init: keeps CLEAR_SCHEMA_ON_INIT=YES" "${env_file}" "CLEAR_SCHEMA_ON_INIT=YES"

run_setup "${project}" wiz_clear_schema_on_init=NO "${common_without_clearing[@]}" "${SQLNET[@]}" -- -a -w
assert_line "wiz_clear_schema_on_init=NO wins over the previous YES" "${env_file}" "CLEAR_SCHEMA_ON_INIT=NO"

run_setup "${project}" CLEAR_SCHEMA_ON_INIT=YES "${common_without_clearing[@]}" "${SQLNET[@]}" -- -a -w
assert_line "an environment override of CLEAR_SCHEMA_ON_INIT is written" "${env_file}" "CLEAR_SCHEMA_ON_INIT=YES"

#########################################
# REST
#########################################

for variant in "-a -w" "-a"; do
  project="$(new_project REST)"
  env_file="${project}/apply.env"
  customize "${project}"

  # shellcheck disable=SC2086
  run_setup "${project}" "${COMMON[@]}" "${REST[@]}" -- ${variant}
  assert_eq "REST ${variant}: exits 0" "0" "${rc}"
  assert_line "REST ${variant}: keeps REST_PROXY" "${env_file}" "REST_PROXY=http://proxy.example.com:8080"
  assert_line "REST ${variant}: keeps REST_CLIENT_TOKEN as an assignment" "${env_file}" "REST_CLIENT_TOKEN=0123abcd"
  assert_line "REST ${variant}: keeps APP_OFFSET" "${env_file}" "APP_OFFSET=1000"

  # a second run changes nothing
  cp "${env_file}" "${WORK}/before"
  # shellcheck disable=SC2086
  run_setup "${project}" "${COMMON[@]}" "${REST[@]}" -- ${variant}
  assert_eq "REST ${variant}: a second run gives the same apply.env" "" "$(diff "${WORK}/before" "${env_file}")"
done

#########################################
# the client token is a secret
#########################################

project="$(new_project REST)"
env_file="${project}/apply.env"
run_setup "${project}" REST_CLIENT_TOKEN=env_token "${COMMON[@]}" "${REST[@]}" -- -a -w
assert_line "client token from the environment is not written" "${env_file}" \
  "# REST_CLIENT_TOKEN=  # set to the value printed once by the rest_compile install script (exec rest_compile.rotate_client_token for a new one)"
assert_no_match "client token from the environment: no assignment" "${env_file}" "^REST_CLIENT_TOKEN="

project="$(new_project REST)"
env_file="${project}/apply.env"
customize "${project}"
run_setup "${project}" REST_CLIENT_TOKEN=env_token "${COMMON[@]}" "${REST[@]}" -- -a -w
assert_line "client token from the environment: the stored one is kept" "${env_file}" "REST_CLIENT_TOKEN=0123abcd"

run_setup "${project}" wiz_rest_client_token=new_token "${COMMON[@]}" "${REST[@]}" -- -a -w
assert_line "wiz_rest_client_token replaces the stored one" "${env_file}" "REST_CLIENT_TOKEN=new_token"

project="$(mktemp -d "${WORK}/project.XXXXXX")"
ln -s "${DBFLOW_DIR}" "${project}/.dbFlow"
run_setup "${project}" wiz_project_mode=S wiz_rest_client_token=first_token "${COMMON[@]}" "${REST[@]}" -- -g foo -w
assert_line "new project: wiz_rest_client_token is written" "${project}/apply.env" "REST_CLIENT_TOKEN=first_token"

#########################################
# retired names
#########################################

project="$(new_project REST)"
env_file="${project}/apply.env"
cat >> "${env_file}" <<'EOF'
REST_APP_ID_MAP="100:200"
DO_NOT_CLEAR_SCHEMA_ON_INIT=YES
DB_PASSWORD=plain
DB_ADMINUSER=sys
USE_PROXY=TRUE
APEX_USER=ADMIN
EOF
run_setup "${project}" "${COMMON[@]}" "${REST[@]}" -- -a -w
assert_no_match "retired names are dropped" "${env_file}" \
  "^(REST_APP_ID_MAP|DO_NOT_CLEAR_SCHEMA_ON_INIT|DB_PASSWORD|DB_ADMINUSER|USE_PROXY|APEX_USER)="

project="$(new_project REST)"
env_file="${project}/apply.env"
customize "${project}"
run_setup "${project}" "${COMMON[@]}" "${REST[@]}" -- -a -w
run_setup "${project}" "${COMMON[@]}" "${SQLNET[@]}" -- -a -w
assert_eq "REST to SQLNET: exits 0" "0" "${rc}"
assert_no_match "REST to SQLNET: leaves out the REST lines" "${env_file}" "^(# )?REST_"
assert_line "REST to SQLNET: keeps APP_OFFSET" "${env_file}" "APP_OFFSET=1000"

echo
echo "${passes} passed, ${failures} failed"
[[ ${failures} -eq 0 ]]
