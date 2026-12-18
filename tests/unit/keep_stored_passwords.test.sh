#!/usr/bin/env bash
# Unit tests for stored passwords when regenerating apply.env (issue #112):
# re-running `setup.sh -a` (with or without -w) keeps DB_APP_PWD and
# DB_ADMIN_PWD as they are in apply.env unless a new password is given, only
# while their user stays the same, and never writes a password from the
# environment. No database needed.
#
#   bash tests/unit/keep_stored_passwords.test.sh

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

# line_of <file> <name> : the line that assigns <name> in the file
line_of() {
  grep -E "^$2=" "$1" 2>/dev/null
}

# encoded <password> : the stored form of a password
encoded() {
  printf '"!%s"' "$(printf '%s\n' "$1" | base64 | tr -d '\n')"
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

# new_project [<var=value>...] : a generated SINGLE x SQLNET project, prints its path
new_project() {
  local project
  project="$(mktemp -d "${WORK}/project.XXXXXX")"
  ln -s "${DBFLOW_DIR}" "${project}/.dbFlow"
  run_setup "${project}" wiz_project_mode=S "${COMMON[@]}" "${SQLNET[@]}" "$@" -- -g foo -w
  [[ ${rc} -eq 0 ]] || echo "setup.sh -g foo -w failed: ${out}" >&2
  echo "${project}"
}

# hint <project> <pwd_name> <user_name> <user> : the wizard's password hint
hint() {
  (cd "$1" && env -i PATH="${PATH}" HOME="${HOME}" bash -c '
    source .dbFlow/lib.sh
    eval "$(sed -n -e "/^function env_assignment()/,/^}/p" \
                   -e "/^function previous_apply_value()/,/^}/p" \
                   -e "/^function stored_secret_line()/,/^}/p" \
                   -e "/^function stored_password_line()/,/^}/p" \
                   -e "/^function password_hint()/,/^}/p" .dbFlow/setup.sh)"
    password_hint "$@"' _ "$2" "$3" "$4")
}

APP_LINE="DB_APP_PWD=$(encoded app_secret)"
ADMIN_LINE="DB_ADMIN_PWD=$(encoded admin_secret)"
STORED=( wiz_db_app_pwd=app_secret wiz_db_admin_pwd=admin_secret )

#########################################
# a new project
#########################################

project="$(new_project)"
assert_eq "new project: empty DB_APP_PWD" "DB_APP_PWD=" "$(line_of "${project}/apply.env" DB_APP_PWD)"
assert_eq "new project: empty DB_ADMIN_PWD" "DB_ADMIN_PWD=" "$(line_of "${project}/apply.env" DB_ADMIN_PWD)"
assert_eq "new project: hint says asked for" "leave blank and you will be asked for" \
  "$(hint "${project}" DB_APP_PWD DB_APP_USER foo)"

project="$(new_project "${STORED[@]}")"
assert_eq "new project: given passwords are stored" "${APP_LINE} ${ADMIN_LINE}" \
  "$(line_of "${project}/apply.env" DB_APP_PWD) $(line_of "${project}/apply.env" DB_ADMIN_PWD)"
assert_eq "stored password: hint says keep" "leave blank to keep the stored password" \
  "$(hint "${project}" DB_APP_PWD DB_APP_USER foo)"
assert_eq "stored password of another user: hint says asked for" "leave blank and you will be asked for" \
  "$(hint "${project}" DB_ADMIN_PWD DB_ADMIN_USER admin)"

#########################################
# re-running keeps the stored passwords
#########################################

for variant in "-a -w" "-a"; do
  project="$(new_project "${STORED[@]}")"
  # shellcheck disable=SC2086
  run_setup "${project}" "${COMMON[@]}" "${SQLNET[@]}" -- ${variant}
  assert_eq "${variant}: exits 0" "0" "${rc}"
  assert_eq "${variant}: keeps DB_APP_PWD" "${APP_LINE}" "$(line_of "${project}/apply.env" DB_APP_PWD)"
  assert_eq "${variant}: keeps DB_ADMIN_PWD" "${ADMIN_LINE}" "$(line_of "${project}/apply.env" DB_ADMIN_PWD)"
done

project="$(new_project "${STORED[@]}")"
run_setup "${project}" wiz_db_app_pwd= wiz_db_admin_pwd= "${COMMON[@]}" "${SQLNET[@]}" -- -a -w
assert_eq "empty wiz_db_*_pwd: keeps DB_APP_PWD" "${APP_LINE}" "$(line_of "${project}/apply.env" DB_APP_PWD)"
assert_eq "empty wiz_db_*_pwd: keeps DB_ADMIN_PWD" "${ADMIN_LINE}" "$(line_of "${project}/apply.env" DB_ADMIN_PWD)"

project="$(new_project "${STORED[@]}")"
run_setup "${project}" wiz_db_app_pwd=new_secret "${COMMON[@]}" "${SQLNET[@]}" -- -a -w
assert_eq "given wiz_db_app_pwd replaces the stored one" "DB_APP_PWD=$(encoded new_secret)" \
  "$(line_of "${project}/apply.env" DB_APP_PWD)"
assert_eq "given wiz_db_app_pwd: DB_ADMIN_PWD is kept" "${ADMIN_LINE}" "$(line_of "${project}/apply.env" DB_ADMIN_PWD)"

project="$(new_project "${STORED[@]}")"
cat >> "${project}/apply.env" <<'EOF'
if [[ ${STAGE} == prod ]]; then
  DB_APP_PWD="!cHJvZAo="
fi
EOF
cp "${project}/apply.env" "${WORK}/before"
run_setup "${project}" "${COMMON[@]}" "${SQLNET[@]}" -- -a -w
# an env file holds only assignments (docs/adr/0008)
assert_eq "a password inside an if block stops setup.sh -a" "1" "${rc}"
assert_eq "a password inside an if block: apply.env stays as it is" "" \
  "$(diff "${WORK}/before" "${project}/apply.env")"

#########################################
# the environment
#########################################

project="$(new_project "${STORED[@]}")"
run_setup "${project}" DB_APP_PWD=env_secret "${COMMON[@]}" "${SQLNET[@]}" -- -a -w
assert_eq "password from the environment: the stored line is kept" "${APP_LINE}" \
  "$(line_of "${project}/apply.env" DB_APP_PWD)"

project="$(new_project)"
run_setup "${project}" DB_APP_PWD=env_secret "${COMMON[@]}" "${SQLNET[@]}" -- -a -w
assert_eq "password from the environment: not written without a stored one" "DB_APP_PWD=" \
  "$(line_of "${project}/apply.env" DB_APP_PWD)"

# a stored value that refers to a variable stays a reference: the secret from
# the environment is never written to apply.env
project="$(new_project)"
# shellcheck disable=SC2016 # the literal reference
sed -i.bak 's/^DB_APP_PWD=$/DB_APP_PWD=${CI_SECRET}/' "${project}/apply.env"
run_setup "${project}" CI_SECRET=topsecret "${COMMON[@]}" "${SQLNET[@]}" -- -a -w
# shellcheck disable=SC2016 # the literal reference
assert_eq "password referring to a variable: the reference is kept" 'DB_APP_PWD=${CI_SECRET}' \
  "$(line_of "${project}/apply.env" DB_APP_PWD)"
assert_eq "password referring to a variable: the secret is not written" "" \
  "$(grep -F topsecret "${project}/apply.env")"

project="$(new_project)"
run_setup "${project}" "${COMMON[@]}" "${REST[@]}" -- -a -w
# shellcheck disable=SC2016 # the literal reference
echo 'REST_CLIENT_TOKEN=${CI_TOKEN}' >> "${project}/apply.env"
run_setup "${project}" CI_TOKEN=topsecret "${COMMON[@]}" "${REST[@]}" -- -a -w
# shellcheck disable=SC2016 # the literal reference
assert_eq "client token referring to a variable: the reference is kept" 'REST_CLIENT_TOKEN=${CI_TOKEN}' \
  "$(line_of "${project}/apply.env" REST_CLIENT_TOKEN)"
assert_eq "client token referring to a variable: the secret is not written" "" \
  "$(grep -F topsecret "${project}/apply.env")"

project="$(new_project "${STORED[@]}")"
sed -i.bak 's/^DB_APP_PWD=.*$/DB_APP_PWD=""  # none yet/' "${project}/apply.env"
assert_eq "empty quoted password with a comment: hint says asked for" "leave blank and you will be asked for" \
  "$(hint "${project}" DB_APP_PWD DB_APP_USER foo)"

#########################################
# the user
#########################################

project="$(new_project "${STORED[@]}")"
run_setup "${project}" "${COMMON[@]}" "${SQLNET[@]}" wiz_db_admin_user=admin wiz_db_app_user=FOO -- -a -w
assert_eq "changed DB_ADMIN_USER drops DB_ADMIN_PWD" "DB_ADMIN_PWD=" "$(line_of "${project}/apply.env" DB_ADMIN_PWD)"
assert_eq "DB_APP_USER in other case keeps DB_APP_PWD" "${APP_LINE}" "$(line_of "${project}/apply.env" DB_APP_PWD)"

project="$(new_project "${STORED[@]}")"
run_setup "${project}" "${COMMON[@]}" "${SQLNET[@]}" wiz_db_app_user=bar -- -a -w
assert_eq "changed DB_APP_USER drops DB_APP_PWD" "DB_APP_PWD=" "$(line_of "${project}/apply.env" DB_APP_PWD)"

#########################################
# switching to REST
#########################################

project="$(new_project "${STORED[@]}")"
run_setup "${project}" "${COMMON[@]}" "${REST[@]}" -- -a -w
assert_eq "SQLNET to REST: exits 0" "0" "${rc}"
assert_eq "SQLNET to REST: no passwords" "" "$(grep -E '^DB_(APP|ADMIN)_PWD' "${project}/apply.env")"

echo
echo "${passes} passed, ${failures} failed"
[[ ${failures} -eq 0 ]]
