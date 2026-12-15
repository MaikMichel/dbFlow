#!/usr/bin/env bash
# Unit tests for environment overrides (issue #53,
# docs/adr/0002-environment-overrides-apply-env.md): every variable that exists
# in the environment when a script starts wins over the same variable in
# apply.env, even when it is empty. Values from the environment are never
# written back to apply.env.
# No database needed.
#
#   bash tests/unit/env_overrides.test.sh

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

assert_contains() {
  local name=$1 needle=$2 haystack=$3
  if [[ "${haystack}" == *"${needle}"* ]]; then pass "${name}"; else fail "${name}" "expected to find '${needle}' in: ${haystack}"; fi
}

assert_not_contains() {
  local name=$1 needle=$2 haystack=$3
  if [[ "${haystack}" != *"${needle}"* ]]; then pass "${name}"; else fail "${name}" "did not expect '${needle}' in: ${haystack}"; fi
}

# Creates a fresh project dir with the given apply.env content, prints its path.
make_project() {
  local project
  project="$(mktemp -d "${WORK}/project.XXXXXX")"
  printf '%s\n' "$1" > "${project}/apply.env"
  echo "${project}"
}

# Runs a snippet in a fresh bash in project $1 that has sourced lib.sh.
# The caller's environment (VAR=... in front) is the script's environment.
in_lib() {
  (cd "$1" && bash -c "source '${DBFLOW_DIR}/lib.sh'; set +o errexit; $2" 2>&1)
}

#########################################
# source_apply_env
#########################################

project="$(make_project $'DB_TNS=file_tns\nDB_APP_PWD=')"
out="$(DB_APP_PWD=from_env in_lib "${project}" 'source_apply_env; echo "tns=[${DB_TNS}] pwd=[${DB_APP_PWD}]"')"
assert_contains "an exported DB_APP_PWD survives a blank DB_APP_PWD= line in apply.env" "tns=[file_tns] pwd=[from_env]" "${out}"

project="$(make_project $'DB_TNS=file_tns\nSTAGE=file_stage')"
out="$(STAGE= in_lib "${project}" 'source_apply_env; echo "tns=[${DB_TNS}] stage=[${STAGE}]"')"
assert_contains "an exported empty variable overrides a non-empty apply.env value" "tns=[file_tns] stage=[]" "${out}"

project="$(make_project $'DB_TNS=file_tns\nDB_APP_PWD=file_pwd\nSTAGE=file_stage')"
out="$(DB_TNS=env_tns DB_APP_PWD=env_secret in_lib "${project}" 'source_apply_env')"
assert_contains "the override line names the variables taken from the environment" "DB_TNS, DB_APP_PWD <- environment" "${out}"
assert_not_contains "the override line never shows a value" "env_secret" "${out}"
assert_not_contains "the override line does not name variables taken from apply.env" "STAGE" "${out}"

project="$(make_project $'DB_TNS=file_tns\nDB_APP_PWD=file_pwd')"
out="$(unset DB_TNS DB_APP_PWD; in_lib "${project}" 'source_apply_env')"
assert_not_contains "no override line when nothing came from the environment" "<- environment" "${out}"

#########################################
# dbFlow scripts: the environment is recorded before build.env is sourced
#########################################

# A project with .dbFlow, build.env ($2) and apply.env ($1). Prints its path.
make_script_project() {
  local project
  project="$(make_project "$1")"
  ln -s "${DBFLOW_DIR}" "${project}/.dbFlow"
  printf '%s\n' "$2" > "${project}/build.env"
  echo "${project}"
}

for script in apply.sh build.sh; do
  project="$(make_script_project $'DB_TNS=file_tns\nSTAGE=file_stage\nDB_APP_PWD=' $'export DB_TNS=build_tns\nSTAGE=build_stage')"
  out="$(unset DB_TNS STAGE; DB_APP_PWD=env_secret bash -c "cd '${project}' && .dbFlow/${script} --help" 2>&1 </dev/null)"
  assert_contains "${script}: an exported variable is taken from the environment" "DB_APP_PWD <- environment" "${out}"
  assert_not_contains "${script}: variables set by build.env are not environment values" "DB_TNS" "${out}"
  assert_not_contains "${script}: plain build.env variables are not environment values" "STAGE" "${out}"
done

#########################################
echo
echo "${passes} passed, ${failures} failed"
[[ ${failures} -eq 0 ]]
