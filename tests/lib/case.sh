#!/usr/bin/env bash
# Runs the steps of one test case (GLOSSARY.md: Test case) in the runner
# container; started by tests/run.sh as
#
#   bash /dbflow/tests/lib/case.sh <case>
#
# Steps (decided on #45):
#   1. generate a git project (setup.sh -g <project> -w, wiz_* exported; FLEX
#      adds the case's schemas and, with --add_workspace, its workspace) and
#      setup.sh --install; the project must use the case's workspace (and no
#      APP_ID_MAP: the fixture has the case's APP_ID), and the install must
#      create the workspace
#   2. fixture v1: init build and apply.sh --init on the empty schemas, without
#      schema clearing
#   3. fixture v2: patch build and apply.sh --patch
#   4. apply.sh --init without CLEAR_SCHEMA_ON_INIT on the filled schemas must
#      fail with ORA-00955, raised by tables/t_item.sql (docs/adr/0004)
#   5. apply.sh --init with CLEAR_SCHEMA_ON_INIT=YES must succeed
#   6. (RELEASE=YES only) release.sh develop -> master
# Before it is committed, each fixture snapshot gets gentest.sh's path coverage
# (--init --hooks for v1, --patch --hooks for v2, tests/lib/fixture.sh), whose
# global post hook fails a deployment that does not call every generated file
# once, in order.
# The fixture version's checks.sql runs after every deployment that must
# succeed, as the app schema (run_checks). The patch's apply log must show the
# facts of the fixture's patch_log.expect (tests/lib/deploy_log.sh).
# Pass rule: tests/lib/assert.sh.
#
# Layout of /work/<case>:
#   project/   the generated git project (dbFlow as .dbFlow -> /dbflow), branch develop
#   instance/  the target instance: build.env, apply.env, .dbFlow; apply.sh runs here
#   origin.git the project's remote, for release.sh
#   steps/     the output of every step
# On failure the folder is copied to /out/<case> (tests/out/<case> on the host),
# however case.sh ends; if it ends before the folder is set up, /out/<case>
# gets case-exit.txt instead.
#
# After a failed step, every later step is reported as SKIP.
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

# shellcheck source=common.sh
source "${TESTS_DIR}/lib/common.sh"
# shellcheck source=assert.sh
source "${TESTS_DIR}/lib/assert.sh"
# shellcheck source=fixture.sh
source "${TESTS_DIR}/lib/fixture.sh"
# shellcheck source=deploy_log.sh
source "${TESTS_DIR}/lib/deploy_log.sh"

# WORK holds this run's case once main has set it up, before that a stale one
WORK_READY=NO

# collect_failure <exit-code> : the failure folder /out/<case>
collect_failure() {
  rm -rf "/out/${CASE:?}"
  mkdir -p "/out/${CASE}"
  if [[ ${WORK_READY} == "YES" ]]; then
    log "Copying ${WORK} to /out/${CASE}"
    # a bind-mounted /out (Docker Desktop on macOS) refuses the runner's owner
    # and the times of a symlink (.dbFlow -> /dbflow), and cp would report each
    # file; the owner is set below, the dbFlow logs carry the time in their name
    cp -a --no-preserve=ownership,timestamps "${WORK}/." "/out/${CASE}/"
  else
    echo "case.sh ended with exit $1 before ${WORK} was set up; its output is in the run's output" \
      > "/out/${CASE}/case-exit.txt"
  fi
  chown -R "${HOST_UID:-0}:${HOST_GID:-0}" "/out/${CASE}" 2> /dev/null || true
}

# however case.sh ends (a failed step, an exit or an unbound variable), a
# failure gets its folder; pass (0) and skip (77) do not
on_exit() {
  local rc=$?
  [[ ${rc} -eq 0 || ${rc} -eq 77 ]] || collect_failure "${rc}"
}
trap on_exit EXIT

[[ -f "${CASE_FILE}" ]] || { echo "case.sh: no test case ${CASE}" >&2; exit 1; }

# the case's settings are never exported, so they cannot override apply.env
# (docs/adr/0002)
CASE_PROJECT="$(case_value "${CASE_FILE}" PROJECT)"
CASE_MODE="$(case_value "${CASE_FILE}" PROJECT_MODE)"
CASE_CONN="$(case_value "${CASE_FILE}" CONN_MODE)"
CASE_REST_AUTH="$(case_value "${CASE_FILE}" REST_AUTH)"
CASE_SQLCLI="$(case_value "${CASE_FILE}" SQLCLI)"
CASE_APP_USER="$(case_value "${CASE_FILE}" DB_APP_USER)"
CASE_WORKSPACE="$(case_value "${CASE_FILE}" WORKSPACE)"
CASE_APP_ID="$(case_value "${CASE_FILE}" APP_ID)"
CASE_RELEASE="$(case_value "${CASE_FILE}" RELEASE)"
# the schemas of the fixture's data, logic and app parts (tests/lib/fixture.sh)
CASE_SCHEMA_LIST="$(fixture_schemas "${CASE_FILE}")" || exit 1
read -r CASE_DATA CASE_LOGIC CASE_APP <<< "${CASE_SCHEMA_LIST}"

# git in the generated project, without any user config
export GIT_AUTHOR_NAME="dbFlow harness" GIT_AUTHOR_EMAIL="harness@dbflow.invalid"
export GIT_COMMITTER_NAME="${GIT_AUTHOR_NAME}" GIT_COMMITTER_EMAIL="${GIT_AUTHOR_EMAIL}"
export GIT_CONFIG_GLOBAL="${WORK}/gitconfig"
unset DBFLOW_JENKINS CLEAR_SCHEMA_ON_INIT

#########################################
# helpers, each returns non-zero on the first failing command

# sql_as_system [<file> [<arg>...]] : runs a script as SYSTEM in FREEPDB1;
# without a file, the script on stdin
sql_as_system() {
  local connect="system/${DB_SYS_PWD}@${DB_TNS}"
  if [[ $# -eq 0 ]]; then
    sqlplus -s -L "${connect}"
    return
  fi
  local file=$1
  shift
  sqlplus -s -L "${connect}" @"${file}" "$@" < /dev/null
}

# count_as_system <select count(*) ...> : prints the count, nothing else
count_as_system() {
  sql_as_system <<SQL | tr -d '[:space:]'
set heading off feedback off pagesize 0
$1;
exit
SQL
}

# app_connect : the connect string of the app schema, the way dbFlow connects
# (ADR 0007): DB_APP_USER itself when it is the app schema (SINGLE), else
# DB_APP_USER as proxy for it (MULTI, FLEX)
app_connect() {
  local app_upper user_upper
  app_upper="$(echo "${CASE_APP}" | tr '[:lower:]' '[:upper:]')"
  user_upper="$(echo "${CASE_APP_USER}" | tr '[:lower:]' '[:upper:]')"
  if [[ "${app_upper}" == "${user_upper}" ]]; then
    echo "${CASE_APP_USER}/${APP_PWD}@${DB_TNS}"
  else
    echo "${CASE_APP_USER}[${CASE_APP}]/${APP_PWD}@${DB_TNS}"
  fi
}

# run_checks <version> : the fixture version's checks.sql as the app schema,
# which has no special privileges, with the data, logic and app schema, the
# APP_ID and the workspace as its arguments
run_checks() {
  echo "--- checks.sql of fixture $1, as ${CASE_APP}"
  sqlplus -s -L "$(app_connect)" @"$(fixture_checks "$1")" \
    "${CASE_DATA}" "${CASE_LOGIC}" "${CASE_APP}" "${CASE_APP_ID}" "${CASE_WORKSPACE}" < /dev/null
}

# render_fixture <version> : the fixture version as the project's snapshot,
# with gentest.sh's path coverage (v1: --init --hooks, later: --patch --hooks),
# committed; the coverage's post hook fails the deployment with ORA-20002 when
# a scanned folder or hook is not called once, in order
render_fixture() {
  fixture_render "$1" "${CASE_FILE}" "${PROJECT_DIR}" || return 1
  echo "--- gentest.sh into fixture $1"
  fixture_gentest "$1" "${CASE_FILE}" "${PROJECT_DIR}" || return 1
  commit_all "fixture $1"
}

# commit_all <message>
commit_all() {
  git -C "${PROJECT_DIR}" add -A && git -C "${PROJECT_DIR}" commit -q -m "$1"
}

# in_project / in_instance <command>... : runs a dbFlow script there, without a terminal
in_project()  { (cd "${PROJECT_DIR}" && "$@" < /dev/null); }
in_instance() { (cd "${INSTANCE_DIR}" && "$@" < /dev/null); }

# 0 if the case's schemas, DB_APP_USER or workspace exist already (a local
# rerun on the same DB), so --install needs --force
already_installed() {
  local count
  count="$(count_as_system "select (select count(*) from dba_users
                 where username in (upper('${CASE_DATA}'), upper('${CASE_LOGIC}'), upper('${CASE_APP}'), upper('${CASE_APP_USER}')))
     + (select count(*) from apex_workspaces where workspace = upper('${CASE_WORKSPACE}'))
  from dual")"
  [[ "${count}" =~ ^[0-9]+$ && ${count} -gt 0 ]]
}

# FLEX: "you have to create the schemas by your own" (build.env). Each schema
# of the fixture's parts gets a user script like MULTI's, proxied by
# DB_APP_USER (its schema folder comes with the fixture); the app schema gets
# the workspace with --add_workspace.
flex_add_schemas_and_workspace() {
  local schema n=1
  for schema in $(printf '%s\n' "${CASE_DATA}" "${CASE_LOGIC}" "${CASE_APP}" | awk '!seen[$0]++'); do
    echo "--- FLEX: schema ${schema}"
    sed -e "s/\^schema_name/${schema}/g" -e "s/\^wiz_db_app_user/${CASE_APP_USER}/g" \
      /dbflow/scripts/setup/users/01_schema.sql > "${PROJECT_DIR}/db/_setup/users/0${n}_create_${schema}.sql" || return 1
    n=$((n + 1))
  done
  echo "--- FLEX: workspace ${CASE_WORKSPACE} on schema ${CASE_APP}"
  mkdir -p "${PROJECT_DIR}/apex/${CASE_APP}" || return 1
  in_project bash .dbFlow/setup.sh --add_workspace "${CASE_WORKSPACE}"
}

# the generated project uses the case's workspace, and no APP_ID_MAP: the
# fixture's app has the case's APP_ID already
check_generated() {
  local ws
  if [[ ${CASE_MODE} != "FLEX" ]]; then
    ws="$(case_value "${PROJECT_DIR}/build.env" WORKSPACE)"
    if [[ "${ws}" != "${CASE_WORKSPACE}" ]]; then
      echo "build.env has WORKSPACE=${ws}, the case expects WORKSPACE=${CASE_WORKSPACE}"
      return 1
    fi
  fi
  if grep -q '^APP_ID_MAP=' "${PROJECT_DIR}/apply.env"; then
    echo "apply.env sets APP_ID_MAP, the case expects none: $(grep '^APP_ID_MAP=' "${PROJECT_DIR}/apply.env")"
    return 1
  fi
}

# setup.sh --install created the case's workspace
check_workspace_installed() {
  echo "--- workspace ${CASE_WORKSPACE} exists"
  [[ "$(count_as_system "select count(*) from apex_workspaces where workspace = upper('${CASE_WORKSPACE}')")" == "1" ]] || {
    echo "setup.sh --install did not create the workspace ${CASE_WORKSPACE}"
    return 1
  }
}

# The fixture has REST modules. A project with REST modules REST-enables its
# app schema in db/_setup, which the generated project lacks: without that,
# apply.sh's first step (REST modules unpublished) prints ORA-20012 "Schema
# not REST enabled" on the v1 init.
ords_enable_app_schema() {
  echo "--- ORDS-enable ${CASE_APP}"
  sql_as_system <<SQL
whenever sqlerror exit failure
begin
  ords_admin.enable_schema(
      p_enabled             => true,
      p_schema              => upper('${CASE_APP}'),
      p_url_mapping_type    => 'BASE_PATH',
      p_url_mapping_pattern => lower('${CASE_APP}'),
      p_auto_rest_auth      => false);
  commit;
end;
/
exit
SQL
}

#########################################
# steps

step_generate() {
  mkdir -p "${PROJECT_DIR}" "${INSTANCE_DIR}" || return 1
  git init -q --bare "${WORK}/origin.git" || return 1
  git init -q -b develop "${PROJECT_DIR}" || return 1
  git -C "${PROJECT_DIR}" remote add origin "${WORK}/origin.git" || return 1
  ln -s /dbflow "${PROJECT_DIR}/.dbFlow" || return 1

  echo "--- setup.sh -g ${CASE_PROJECT} -w"
  (
    # the wizard names the workspace of SINGLE and MULTI after the project;
    # REST (#71) takes it as wiz_rest_workspace
    export wiz_project_mode="${CASE_MODE}" wiz_conn_mode="${CASE_CONN}" \
           wiz_build_branch=build wiz_create_changelogs=N wiz_depot_path=_depot \
           wiz_stage=develop wiz_sqlcli="${CASE_SQLCLI}" wiz_logpath=_log \
           wiz_clear_schema_on_init=NO \
           wiz_rest_workspace="${CASE_WORKSPACE}" \
           wiz_db_tns="${DB_TNS}" wiz_db_admin_user=sys wiz_db_admin_pwd="${DB_SYS_PWD}" \
           wiz_db_app_user="${CASE_APP_USER}" wiz_db_app_pwd="${APP_PWD}"
    in_project bash .dbFlow/setup.sh -g "${CASE_PROJECT}" -w
  ) || return 1

  if [[ ${CASE_MODE} == "FLEX" ]]; then
    flex_add_schemas_and_workspace || return 1
  fi
  check_generated || return 1

  local force=()
  if already_installed; then
    echo "--- schemas or workspace of ${CASE_PROJECT} exist (rerun on the same DB): --install --force"
    force=(--force)
  fi
  echo "--- setup.sh --install ${force[*]}"
  in_project bash .dbFlow/setup.sh --install "${force[@]}" || return 1
  check_workspace_installed || return 1
  ords_enable_app_schema || return 1

  # the instance gets the environment, the depot stays in the project
  cp "${PROJECT_DIR}/build.env" "${PROJECT_DIR}/apply.env" "${INSTANCE_DIR}/" || return 1
  sed -i 's|^DEPOT_PATH=.*|DEPOT_PATH=../project/_depot|' "${INSTANCE_DIR}/apply.env" || return 1
  ln -s /dbflow "${INSTANCE_DIR}/.dbFlow" || return 1

  commit_all "generated ${CASE_PROJECT}"
}

step_init() {
  render_fixture v1 || return 1
  git -C "${PROJECT_DIR}" tag v1 || return 1
  echo "--- build.sh --init --version 1.0.0"
  in_project bash .dbFlow/build.sh --init --version 1.0.0 || return 1
  echo "--- apply.sh --init --version 1.0.0"
  in_instance bash .dbFlow/apply.sh --init --version 1.0.0 || return 1
  run_checks v1
}

# check_patch_log <version> : the newest apply log of the patch to <version>
# shows the facts of the fixture version's patch_log.expect, if it has one
check_patch_log() {
  local expect log
  expect="$(fixture_patch_log_expect "$1")"
  [[ -f "${expect}" ]] || return 0
  log="$(ls -t "${INSTANCE_DIR}"/_log/success/2.0.0/*_dpl_patch_2.0.0.log 2> /dev/null | head -n 1)"
  echo "--- the patch log ${log#"${WORK}/"} shows the facts of fixture $1's patch_log.expect"
  deploy_log_check "${log}" "${expect}"
}

step_patch() {
  render_fixture v2 || return 1
  echo "--- build.sh --patch --version 2.0.0 --start v1"
  in_project bash .dbFlow/build.sh --patch --version 2.0.0 --start v1 || return 1
  echo "--- apply.sh --patch --version 2.0.0"
  in_instance bash .dbFlow/apply.sh --patch --version 2.0.0 || return 1
  check_patch_log v2 || return 1
  run_checks v2
}

# must fail: the build must work, the apply must stop on ORA-00955; prints
# the file that raised it (main expects tables/t_item.sql)
step_init_without_clearing() {
  local log
  echo "--- build.sh --init --version 2.0.0"
  if ! in_project bash .dbFlow/build.sh --init --version 2.0.0; then
    echo "build.sh --init failed, so the apply was not tried"
    return 1
  fi
  echo "--- CLEAR_SCHEMA_ON_INIT=NO apply.sh --init --version 2.0.0"
  CLEAR_SCHEMA_ON_INIT=NO in_instance bash .dbFlow/apply.sh --init --version 2.0.0 && return 0
  log="$(ls -t "${INSTANCE_DIR}"/_log/failure/2.0.0/*_dpl_init_2.0.0.log 2> /dev/null | head -n 1)"
  echo "--- the file in ${log#"${WORK}/"} that raised the first ORA-00955"
  echo "ORA-00955 raised by $(deploy_log_error_file "${log}" 'ORA-00955')"
  return 1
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

main() {
  log "Test case ${CASE}: ${CASE_MODE} x ${CASE_CONN} x ${CASE_SQLCLI}, project ${CASE_PROJECT}, workspace ${CASE_WORKSPACE}"
  if [[ ${CASE_CONN} == "REST" ]]; then
    echo "SKIP - ${CASE}: the REST install and the REST steps (${CASE_REST_AUTH} auth) come with #71"
    return 77
  fi

  rm -rf "${WORK}"
  mkdir -p "${STEPS_DIR}"
  WORK_READY=YES
  # the dbFlow logs of build.sh (project) and apply.sh (instance) are scanned too
  export ASSERT_LOG_DIRS="${PROJECT_DIR} ${INSTANCE_DIR}"

  # after a failed step, every later step is reported as SKIP
  local rc=0
  assert_next 1 "generate the project and setup.sh --install" ok "${STEPS_DIR}/1-generate.log" step_generate || rc=1
  assert_next 2 "fixture v1: init build and apply --init on empty schemas" ok "${STEPS_DIR}/2-v1-init.log" step_init || rc=1
  assert_next 3 "fixture v2: patch build and apply --patch" ok "${STEPS_DIR}/3-v2-patch.log" step_patch || rc=1
  assert_next 4 "apply --init without CLEAR_SCHEMA_ON_INIT must fail with ORA-00955 from T_ITEM" \
    "fail:^ORA-00955 raised by db/[^/]+/tables/t_item\.sql$" \
    "${STEPS_DIR}/4-init-without-clearing.log" step_init_without_clearing || rc=1
  assert_next 5 "apply --init with CLEAR_SCHEMA_ON_INIT=YES" ok "${STEPS_DIR}/5-init-with-clearing.log" step_init_with_clearing || rc=1
  if [[ ${CASE_RELEASE} == "YES" ]]; then
    assert_next 6 "release.sh develop -> master" ok "${STEPS_DIR}/6-release.log" step_release || rc=1
  fi

  echo "--- ${CASE}: ${ASSERT_RESULTS[*]}"
  return "${rc}"
}

main
