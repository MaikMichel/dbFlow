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

# a dbFlow script started by another one (setup.sh runs install_*.sh) reuses
# the recording of the first script: its exports are not environment values
project="$(make_project $'DB_TNS=file_tns\nDB_APP_PWD=file_pwd\nNLS_LANG=file_nls')"
cat > "${project}/child.sh" <<EOF
source '${DBFLOW_DIR}/lib.sh'
source_apply_env
echo "child: tns=[\${DB_TNS}] pwd=[\${DB_APP_PWD}] nls=[\${NLS_LANG}]"
EOF
out="$(unset DB_TNS NLS_LANG; DB_APP_PWD=env_pwd in_lib "${project}" \
  'source_apply_env; export DB_TNS=parent_tns; bash ./child.sh')"
assert_contains "a child script takes the parent's exports from apply.env, not from the environment" \
  "child: tns=[file_tns] pwd=[env_pwd] nls=[file_nls]" "${out}"
assert_eq "the override line is printed once, also when a child script loads apply.env" \
  "1" "$(grep -c '<- environment' <<< "${out}")"
assert_not_contains "a child script does not attribute the parent's exports to the environment" "DB_TNS" "${out}"
assert_not_contains "a child script does not attribute lib.sh's exports to the environment" "NLS_LANG" "${out}"

# the way setup.sh starts install_*.sh: from a script file, in a sub folder,
# as an executable, with more commands after it
mkdir -p "${project}/features"
cat > "${project}/features/install_x.sh" <<EOF
#!/usr/bin/env bash
source '${DBFLOW_DIR}/lib.sh'
load_project_env ..
echo "install_x: tns=[\${DB_TNS}] pwd=[\${DB_APP_PWD}]"
EOF
chmod +x "${project}/features/install_x.sh"
cat > "${project}/setup_like.sh" <<EOF
source '${DBFLOW_DIR}/lib.sh'
load_project_env
export DB_TNS=parent_tns
cd features
"./install_x.sh" YES
cd ..
echo "after"
EOF
out="$(cd "${project}" && unset DB_TNS NLS_LANG && DB_APP_PWD=env_pwd bash ./setup_like.sh 2>&1 </dev/null)"
assert_contains "an install script started like setup.sh does reuses the recording of setup.sh" \
  "install_x: tns=[file_tns] pwd=[env_pwd]" "${out}"
assert_eq "an install script started like setup.sh does prints no second override line" \
  "1" "$(grep -c '<- environment' <<< "${out}")"

# a recording inherited from a process that is not the parent (a shell or a
# wrapper that once sourced lib.sh, a CI step that passes its environment on)
# is stale: the script records its own environment
project="$(make_project $'DB_APP_PWD=\nDB_ADMIN_PWD=')"
out="$(DBFLOW_ENV_NAMES=" PATH " DBFLOW_ENV_OWNER_PID=1 DB_APP_PWD=env_app DB_ADMIN_PWD=env_admin in_lib "${project}" \
  'source_apply_env; validate_passes; echo "app=[${DB_APP_PWD}] admin=[${DB_ADMIN_PWD}]"')"
assert_contains "a stale recording from a non-parent is ignored: the environment wins" \
  "app=[env_app] admin=[env_admin]" "${out}"
assert_contains "a stale recording from a non-parent is ignored: the override line names the environment values" \
  "DB_APP_PWD, DB_ADMIN_PWD <- environment" "${out}"
assert_eq "a stale recording from a non-parent is ignored: the environment values are not written back" \
  $'DB_APP_PWD=\nDB_ADMIN_PWD=' "$(cat "${project}/apply.env")"

project="$(make_project $'DB_APP_PWD=')"
out="$(DBFLOW_ENV_NAMES=" PATH " DB_APP_PWD=env_app in_lib "${project}" 'source_apply_env; echo "app=[${DB_APP_PWD}]"')"
assert_contains "a recording without an owner is ignored: the environment wins" "app=[env_app]" "${out}"

# an interactive shell that sourced lib.sh does not hand its recording down:
# what is exported there later is an environment value for the next run
project="$(make_project $'DB_APP_PWD=')"
cat > "${project}/child.sh" <<EOF
source '${DBFLOW_DIR}/lib.sh'
source_apply_env
echo "child: pwd=[\${DB_APP_PWD}]"
EOF
out="$(cd "${project}" && unset DB_APP_PWD && bash --norc -i -c \
  "source '${DBFLOW_DIR}/lib.sh'; set +o errexit; export DB_APP_PWD=later_export; bash ./child.sh; true" 2>&1 </dev/null)"
assert_contains "an interactive shell that sourced lib.sh does not hand its recording down" \
  "child: pwd=[later_export]" "${out}"

#########################################
# what children inherit
#########################################

out="$(DB_APP_PWD=env_secret in_lib "${PWD}" 'env')"
assert_not_contains "the saved environment values are not exported to child processes" "DBFLOW_ENV_SAVED_" "${out}"

#########################################
# validate_passes
#########################################

apply_env=$'DB_TNS=file_tns\nDB_APP_PWD=file_app\nDB_ADMIN_PWD=\nDBFLOW_X_PWD=file_x'
project="$(make_project "${apply_env}")"
out="$(DB_APP_PWD=env_app DB_ADMIN_PWD=env_admin DBFLOW_X_PWD=env_x in_lib "${project}" \
  'source_apply_env; validate_passes; echo "app=[${DB_APP_PWD}] admin=[${DB_ADMIN_PWD}] x=[${DBFLOW_X_PWD}]"')"
assert_contains "validate_passes keeps the passwords from the environment" "app=[env_app] admin=[env_admin] x=[env_x]" "${out}"
assert_eq "apply.env is unchanged after a run in which all passwords came from the environment" \
  "${apply_env}" "$(cat "${project}/apply.env")"

project="$(make_project $'DB_APP_PWD=file_app\nDB_ADMIN_PWD=file_admin')"
(unset DB_APP_PWD DB_ADMIN_PWD; in_lib "${project}" 'source_apply_env; validate_passes' >/dev/null)
assert_eq "validate_passes still writes back the passwords from apply.env, encoded" \
  "DB_APP_PWD=\"!$(echo file_app | base64)\"|DB_ADMIN_PWD=\"!$(echo file_admin | base64)\"" \
  "$(paste -sd '|' - < "${project}/apply.env")"

project="$(make_project $'DB_APP_PWD=file_app\nDB_ADMIN_PWD=file_admin')"
(unset DB_ADMIN_PWD; DB_APP_PWD=env_app in_lib "${project}" 'source_apply_env; validate_passes' >/dev/null)
assert_eq "validate_passes writes back only the password that came from apply.env" \
  "DB_APP_PWD=file_app|DB_ADMIN_PWD=\"!$(echo file_admin | base64)\"" \
  "$(paste -sd '|' - < "${project}/apply.env")"

project="$(make_project "DB_APP_PWD=\"!$(echo file_app | base64)\"
DB_ADMIN_PWD=\"!$(echo file_admin | base64)\"
DBFLOW_X_PWD=\"!$(echo file_x | base64)\"")"
out="$(unset DB_APP_PWD DB_ADMIN_PWD DBFLOW_X_PWD; in_lib "${project}" \
  'source_apply_env; validate_passes; echo "app=[${DB_APP_PWD}] admin=[${DB_ADMIN_PWD}] x=[${DBFLOW_X_PWD}]"')"
assert_contains "validate_passes decodes the encoded passwords from apply.env" "app=[file_app] admin=[file_admin] x=[file_x]" "${out}"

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

  # build.env keeps its old semantics: DEBUG there enables xtrace, and it is
  # sourced without errexit, as before lib.sh was moved in front of it
  project="$(make_script_project $'XTRACE_MARKER=from_apply_env' $'DEBUG=1')"
  out="$(unset DEBUG; bash -c "cd '${project}' && .dbFlow/${script} --help" 2>&1 </dev/null)"
  assert_contains "${script}: DEBUG in build.env enables xtrace" "XTRACE_MARKER=from_apply_env" "${out}"

  # --help is parsed after validate_passes, so it runs without a database
  apply_env=$'DB_TNS=file_tns\nDB_APP_PWD=file_app\nDB_ADMIN_PWD=\nDBFLOW_X_PWD=file_x'
  project="$(make_script_project "${apply_env}" '')"
  (cd "${project}" && DB_APP_PWD=env_app DB_ADMIN_PWD=env_admin DBFLOW_X_PWD=env_x \
    bash ".dbFlow/${script}" --help >/dev/null 2>&1 </dev/null)
  assert_eq "${script}: apply.env is unchanged after a run in which all passwords came from the environment" \
    "${apply_env}" "$(cat "${project}/apply.env")"

  project="$(make_script_project "${apply_env}" '')"
  (cd "${project}" && unset DB_APP_PWD DB_ADMIN_PWD DBFLOW_X_PWD && \
    bash ".dbFlow/${script}" --help >/dev/null 2>&1 </dev/null)
  assert_contains "${script}: a run writes back the passwords from apply.env (the run reaches validate_passes)" \
    "DB_APP_PWD=\"!$(echo file_app | base64)\"" "$(cat "${project}/apply.env")"

  # build.env holds only assignments (docs/adr/0008): a command stops the script
  project="$(make_script_project $'DB_TNS=file_tns' $'false\nSTAGE=build_stage')"
  out="$(bash -c "cd '${project}' && .dbFlow/${script} --help; echo \"exit=[\$?]\"" 2>&1 </dev/null)"
  assert_contains "${script}: a command in build.env stops the script" "./build.env:1: false" "${out}"
  assert_contains "${script}: a command in build.env: exit 1" "exit=[1]" "${out}"
done

#########################################
# rest_compile/test_endpoints.sh: the auto-sourced apply.env follows the rule
#########################################

# stubs: the script stops at the configuration check, before any request
stubs="$(mktemp -d "${WORK}/stubs.XXXXXX")"
for cmd in curl jq unzip; do printf '#!/bin/sh\nexit 1\n' > "${stubs}/${cmd}"; chmod +x "${stubs}/${cmd}"; done

project="$(make_project $'REST_SQL_URL=https://file/deploy\nREST_USES_OAUTH=TRUE\nREST_OAUTH_TOKEN_URL=https://file/token\nREST_OAUTH_BASIC_B64=file_b64')"
out="$(unset REST_SQL_URL REST_USES_OAUTH REST_OAUTH_BASIC_B64; cd "${project}" && \
  REST_OAUTH_TOKEN_URL= PATH="${stubs}:${PATH}" bash "${DBFLOW_DIR}/scripts/setup/rest_compile/test_endpoints.sh" 2>&1 </dev/null)"
assert_contains "test_endpoints.sh: an exported empty REST_OAUTH_TOKEN_URL wins over apply.env" \
  "FATAL: REST_OAUTH_TOKEN_URL is not set" "${out}"
assert_contains "test_endpoints.sh: prints the variables taken from the environment" \
  "REST_OAUTH_TOKEN_URL <- environment" "${out}"

#########################################
echo
echo "${passes} passed, ${failures} failed"
[[ ${failures} -eq 0 ]]
