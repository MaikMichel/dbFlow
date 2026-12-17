#!/usr/bin/env bash
# Runs the steps of one test case (GLOSSARY.md: Test case) in the runner
# container; started by tests/run.sh as
#
#   bash /dbflow/tests/lib/case.sh <case>
#
# Steps (decided on #45):
#   1. generate a git project (setup.sh -g <project> -w, wiz_* exported) and
#      setup.sh --install
#   2. fixture v1: init build and apply.sh --init on the empty schemas, without
#      schema clearing
#   3. fixture v2: patch build and apply.sh --patch
#   4. apply.sh --init without CLEAR_SCHEMA_ON_INIT on the filled schemas must
#      fail with ORA-00955 (docs/adr/0004)
#   5. apply.sh --init with CLEAR_SCHEMA_ON_INIT=YES must succeed
#   6. (RELEASE=YES only) release.sh develop -> master
# The fixture version's checks.sql runs after every deployment that must succeed.
# Pass rule: tests/lib/assert.sh.
#
# Layout of /work/<case>:
#   project/   the generated git project (dbFlow as .dbFlow -> /dbflow), branch develop
#   instance/  the target instance: build.env, apply.env, .dbFlow; apply.sh runs here
#   origin.git the project's remote, for release.sh
#   steps/     the output of every step
# On failure the folder is copied to /out/<case> (tests/out/<case> on the host).
#
# Exits 0 (every step passed), 1 (a step failed) or 77 (skipped).

set -o nounset -o pipefail

CASE=${1:?usage: case.sh <case>}
TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CASE_FILE="${TESTS_DIR}/cases/${CASE}.env"
WORK="/work/${CASE}"
PROJECT_DIR="${WORK}/project"
INSTANCE_DIR="${WORK}/instance"
STEPS_DIR="${WORK}/steps"

# fixed test password of every case's DB_APP_USER, not secret (like versions.env)
APP_PWD="dbFlow_App_70"
DB_TNS="db:1521/FREEPDB1"

# shellcheck source=assert.sh
source "${TESTS_DIR}/lib/assert.sh"
# shellcheck source=fixture.sh
source "${TESTS_DIR}/lib/fixture.sh"

[[ -f "${CASE_FILE}" ]] || { echo "case.sh: no test case ${CASE}" >&2; exit 1; }

# value of KEY in the case file; the case's settings are never exported, so
# they cannot override apply.env (docs/adr/0002)
case_value() {
  sed -n "s/^$1=//p" "${CASE_FILE}" | head -n 1
}

C_PROJECT="$(case_value PROJECT)"
C_MODE="$(case_value PROJECT_MODE)"
C_CONN="$(case_value CONN_MODE)"
C_SQLCLI="$(case_value SQLCLI)"
C_APP_USER="$(case_value DB_APP_USER)"
C_RELEASE="$(case_value RELEASE)"
read -r C_DATA C_LOGIC C_APP <<< "$(fixture_schemas "${C_MODE}" "${C_PROJECT}")"

# git in the generated project, without any user config
export GIT_AUTHOR_NAME="dbFlow harness" GIT_AUTHOR_EMAIL="harness@dbflow.invalid"
export GIT_COMMITTER_NAME="${GIT_AUTHOR_NAME}" GIT_COMMITTER_EMAIL="${GIT_AUTHOR_EMAIL}"
export GIT_CONFIG_GLOBAL="${WORK}/gitconfig"
unset DBFLOW_JENKINS CLEAR_SCHEMA_ON_INIT

log() { echo "### $(date +%H:%M:%S) $*"; }

#########################################
# helpers, each returns non-zero on the first failing command

# sql_as_system <file> [<arg>...] : runs a script as SYSTEM in FREEPDB1
sql_as_system() {
  local file=$1
  shift
  sqlplus -s -L "system/${DB_SYS_PWD}@${DB_TNS}" @"${file}" "$@" < /dev/null
}

# run_checks <version> : the fixture version's checks.sql
run_checks() {
  echo "--- checks.sql of fixture $1"
  sql_as_system "$(fixture_checks "$1")" "${C_DATA}" "${C_LOGIC}" "${C_APP}"
}

# commit_all <message>
commit_all() {
  git -C "${PROJECT_DIR}" add -A && git -C "${PROJECT_DIR}" commit -q -m "$1"
}

# in_project / in_instance <command>... : runs a dbFlow script there, without a terminal
in_project()  { (cd "${PROJECT_DIR}" && "$@" < /dev/null); }
in_instance() { (cd "${INSTANCE_DIR}" && "$@" < /dev/null); }

# 1 if the project's schemas or workspace exist already (a local rerun on the
# same DB), so --install needs --force
already_installed() {
  local count
  count="$(sqlplus -s -L "system/${DB_SYS_PWD}@${DB_TNS}" <<SQL | tr -d '[:space:]'
set heading off feedback off pagesize 0
select (select count(*) from dba_users where username like upper('${C_PROJECT}') || '%')
     + (select count(*) from apex_workspaces where workspace = upper('${C_PROJECT}'))
  from dual;
exit
SQL
)"
  [[ "${count}" =~ ^[0-9]+$ && ${count} -gt 0 ]]
}

#########################################
# steps

step_generate() {
  mkdir -p "${PROJECT_DIR}" "${INSTANCE_DIR}" || return 1
  git init -q --bare "${WORK}/origin.git" || return 1
  git init -q -b develop "${PROJECT_DIR}" || return 1
  git -C "${PROJECT_DIR}" remote add origin "${WORK}/origin.git" || return 1
  ln -s /dbflow "${PROJECT_DIR}/.dbFlow" || return 1

  echo "--- setup.sh -g ${C_PROJECT} -w"
  (
    export wiz_project_mode="${C_MODE}" wiz_conn_mode="${C_CONN}" \
           wiz_build_branch=build wiz_create_changelogs=N wiz_depot_path=_depot \
           wiz_stage=develop wiz_sqlcli="${C_SQLCLI}" wiz_logpath=_log \
           wiz_clear_schema_on_init=NO \
           wiz_db_tns="${DB_TNS}" wiz_db_admin_user=sys wiz_db_admin_pwd="${DB_SYS_PWD}" \
           wiz_db_app_user="${C_APP_USER}" wiz_db_app_pwd="${APP_PWD}"
    in_project bash .dbFlow/setup.sh -g "${C_PROJECT}" -w
  ) || return 1

  if [[ ${C_MODE} == "FLEX" ]]; then
    # FLEX: "you have to create the schemas by your own" (build.env); the
    # schema the fixture uses gets a user script like MULTI's, and the
    # workspace is added with --add_workspace
    echo "--- FLEX: schema ${C_APP} and workspace ${C_PROJECT}"
    sed -e "s/\^schema_name/${C_APP}/g" -e "s/\^wiz_db_app_user/${C_APP_USER}/g" \
      /dbflow/scripts/setup/users/01_schema.sql > "${PROJECT_DIR}/db/_setup/users/01_create_${C_APP}.sql" || return 1
    mkdir -p "${PROJECT_DIR}/apex/${C_APP}" || return 1
    in_project bash .dbFlow/setup.sh --add_workspace "${C_PROJECT}" || return 1
  fi

  local force=()
  if already_installed; then
    echo "--- schemas or workspace of ${C_PROJECT} exist (rerun on the same DB): --install --force"
    force=(--force)
  fi
  echo "--- setup.sh --install ${force[*]}"
  in_project bash .dbFlow/setup.sh --install "${force[@]}" || return 1

  # the instance gets the environment, the depot stays in the project
  cp "${PROJECT_DIR}/build.env" "${PROJECT_DIR}/apply.env" "${INSTANCE_DIR}/" || return 1
  sed -i 's|^DEPOT_PATH=.*|DEPOT_PATH=../project/_depot|' "${INSTANCE_DIR}/apply.env" || return 1
  ln -s /dbflow "${INSTANCE_DIR}/.dbFlow" || return 1

  commit_all "generated ${C_PROJECT}"
}

step_v1() {
  fixture_render v1 "${C_MODE}" "${C_PROJECT}" "${PROJECT_DIR}" || return 1
  commit_all "fixture v1" || return 1
  git -C "${PROJECT_DIR}" tag v1 || return 1
  echo "--- build.sh --init --version 1.0.0"
  in_project bash .dbFlow/build.sh --init --version 1.0.0 || return 1
  echo "--- apply.sh --init --version 1.0.0"
  in_instance bash .dbFlow/apply.sh --init --version 1.0.0 || return 1
  run_checks v1
}

step_v2() {
  fixture_render v2 "${C_MODE}" "${C_PROJECT}" "${PROJECT_DIR}" || return 1
  commit_all "fixture v2" || return 1
  echo "--- build.sh --patch --version 2.0.0 --start v1"
  in_project bash .dbFlow/build.sh --patch --version 2.0.0 --start v1 || return 1
  echo "--- apply.sh --patch --version 2.0.0"
  in_instance bash .dbFlow/apply.sh --patch --version 2.0.0 || return 1
  run_checks v2
}

# must fail: the build must work, the apply must stop on ORA-00955
step_init_without_clearing() {
  echo "--- build.sh --init --version 2.0.0"
  if ! in_project bash .dbFlow/build.sh --init --version 2.0.0; then
    echo "build.sh --init failed, so the apply was not tried"
    return 1
  fi
  echo "--- CLEAR_SCHEMA_ON_INIT=NO apply.sh --init --version 2.0.0"
  CLEAR_SCHEMA_ON_INIT=NO in_instance bash .dbFlow/apply.sh --init --version 2.0.0
}

step_init_with_clearing() {
  echo "--- CLEAR_SCHEMA_ON_INIT=YES apply.sh --init --version 2.0.0"
  CLEAR_SCHEMA_ON_INIT=YES in_instance bash .dbFlow/apply.sh --init --version 2.0.0 || return 1
  run_checks v2
}

# release develop (v2) -> master (v1)
step_release() {
  git -C "${PROJECT_DIR}" branch master v1 || return 1
  git -C "${PROJECT_DIR}" push -q -u origin develop master || return 1
  echo "--- release.sh --source develop --target master --version 2.0.0"
  in_project bash .dbFlow/release.sh --source develop --target master --version 2.0.0 || return 1
  echo "--- the release built ${PROJECT_DIR}/_depot/master/patch_2.0.0.tar.gz"
  [[ -f "${PROJECT_DIR}/_depot/master/patch_2.0.0.tar.gz" ]] || { echo "no patch_2.0.0.tar.gz in _depot/master"; return 1; }
  git -C "${PROJECT_DIR}" ls-remote --tags origin 2.0.0 | grep -q 2.0.0 || { echo "tag 2.0.0 not pushed"; return 1; }
}

#########################################

collect_failure() {
  log "Copying ${WORK} to /out/${CASE}"
  mkdir -p "/out/${CASE}"
  cp -a "${WORK}/." "/out/${CASE}/"
  chown -R "${HOST_UID:-0}:${HOST_GID:-0}" "/out/${CASE}" 2> /dev/null || true
}

main() {
  log "Test case ${CASE}: ${C_MODE} x ${C_CONN} x ${C_SQLCLI}, project ${C_PROJECT}"
  if [[ ${C_CONN} == "REST" ]]; then
    echo "SKIP - ${CASE}: the REST install and the REST steps come with #71"
    return 77
  fi

  rm -rf "${WORK}"
  mkdir -p "${STEPS_DIR}"
  # the dbFlow logs of build.sh (project) and apply.sh (instance) are scanned too
  export ASSERT_LOG_DIRS="${PROJECT_DIR} ${INSTANCE_DIR}"

  local rc=0
  assert_step 1 "generate the project and setup.sh --install" ok "${STEPS_DIR}/1-generate.log" step_generate &&
  assert_step 2 "fixture v1: init build and apply --init on empty schemas" ok "${STEPS_DIR}/2-v1-init.log" step_v1 &&
  assert_step 3 "fixture v2: patch build and apply --patch" ok "${STEPS_DIR}/3-v2-patch.log" step_v2 &&
  assert_step 4 "apply --init without CLEAR_SCHEMA_ON_INIT must fail with ORA-00955" "fail:ORA-00955" \
    "${STEPS_DIR}/4-init-without-clearing.log" step_init_without_clearing &&
  assert_step 5 "apply --init with CLEAR_SCHEMA_ON_INIT=YES" ok "${STEPS_DIR}/5-init-with-clearing.log" step_init_with_clearing || rc=1

  if [[ ${rc} -eq 0 && ${C_RELEASE} == "YES" ]]; then
    assert_step 6 "release.sh develop -> master" ok "${STEPS_DIR}/6-release.log" step_release || rc=1
  fi

  echo "--- ${CASE}: ${ASSERT_RESULTS[*]}"
  [[ ${rc} -eq 0 ]] || collect_failure
  return "${rc}"
}

main
