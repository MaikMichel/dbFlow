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
# The REST cases (CONN_MODE=REST, REST_AUTH oauth or token, #71) install
# rest_compile in step 1 with the installer of their mode, deploy through REST
# in steps 2-5, and add (tests/lib/rest.sh; a step number means the same step
# in every case, so the REST steps start after release.sh's 6):
#   7. a wrong or a missing client token gets 401, an impapp with another
#      target-workspace or target-schema gets 400
#   8. the utPLSQL suite rest_compile_test passes
#   9. an upgrade (the installer re-run) keeps the client token and the OAuth
#      client, and GET compile reports the api_level of rest_compile.pks
#  10. schema clearing that fails (#68): with an AQ queue table in the app
#      schema, apply.sh --init with CLEAR_SCHEMA_ON_INIT=YES must stop in
#      schema clearing with ORA-24005; the queue table is dropped afterwards
#  13. (token-only, #67) the underscore canary: the case talks to ORDS through
#      the nginx of the compose profile cdn (rest_ords_base), and a request with
#      only the legacy file_name header must arrive without it, one with
#      file-name with it
# The SINGLE x SQLNET cases deploy as <PROJECT>_depl, so their schema folder
# <PROJECT> is a label and steps 1-5 check that (docs/adr/0007, #68), and add
# (tests/lib/single.sh):
#  11. a leftover proxy setup (a user <PROJECT> with grant connect through
#      DB_APP_USER) stops apply.sh and exec-sql.sh with exit 2 before any
#      step; the user is dropped afterwards
#  12. a schema password (DBFLOW_<folder>_PWD=wrong) is ignored: apply.sh
#      --init still deploys as DB_APP_USER, exec-sql.sh connects as it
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
# ORDS of the compose project; plain http, so the REST cases set REST_ALLOW_HTTP=TRUE
ORDS_URL="http://ords:8080/ords"
# the same ORDS through the nginx of the compose profile cdn (tests/nginx, #67),
# which drops request headers with an underscore like a CDN does
CDN_URL="http://nginx/ords"

# shellcheck source=common.sh
source "${TESTS_DIR}/lib/common.sh"
# shellcheck source=assert.sh
source "${TESTS_DIR}/lib/assert.sh"
# shellcheck source=fixture.sh
source "${TESTS_DIR}/lib/fixture.sh"
# shellcheck source=deploy_log.sh
source "${TESTS_DIR}/lib/deploy_log.sh"
# shellcheck source=rest.sh
source "${TESTS_DIR}/lib/rest.sh"
# shellcheck source=single.sh
source "${TESTS_DIR}/lib/single.sh"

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
# REST (#71)

# the ORDS base URL the REST case's client talks to: the token-only case
# through the nginx of the compose profile cdn, the OAuth case straight to
# ORDS (rest_base_url)
rest_ords_base() {
  rest_base_url "${CASE_REST_AUTH}" "${ORDS_URL}" "${CDN_URL}"
}

# the case's ORDS alias: ords_enable_app_schema maps the app schema to its
# lowercased name (GLOSSARY.md: ORDS alias)
rest_alias() {
  echo "${CASE_APP}" | tr '[:upper:]' '[:lower:]'
}

# kill_app_sessions : ends the sessions of the app schema, so a rerun on the
# same DB can drop it
kill_app_sessions() {
  echo "--- ending the sessions of ${CASE_APP}"
  sql_as_system <<SQL
whenever sqlerror exit failure
set serveroutput on
begin
  for s in (select sid, serial# serial from v\$session where username = upper('${CASE_APP}')) loop
    execute immediate 'alter system kill session ''' || s.sid || ',' || s.serial || ''' immediate';
    dbms_output.put_line('killed session ' || s.sid || ',' || s.serial);
  end loop;
end;
/
exit
SQL
}

# rest_run_installer <log> : the installer of the case's mode, from the
# project's db/_setup/rest_compile/ (the copy setup.sh made, as a user uploads
# it), run in the app schema; its output (the apply.env lines) goes to <log>
# and the step's output
rest_run_installer() {
  local script dir="${PROJECT_DIR}/db/_setup/rest_compile"
  script="$(rest_install_script "${CASE_REST_AUTH}")" || return 1
  [[ -f "${dir}/${script}" ]] || { echo "setup.sh did not copy ${script} to db/_setup/rest_compile/"; return 1; }
  echo "--- ${script} as ${CASE_APP}"
  (cd "${dir}" && sqlplus -s -L "$(app_connect)" > "$1" 2>&1 <<SQL
whenever sqlerror exit failure
set serveroutput on size unlimited
set linesize 4000
@${script}
exit
SQL
  )
  local rc=$?
  cat "$1"
  return "${rc}"
}

# rest_install : installs rest_compile (GLOSSARY.md: Client token) and writes
# what it prints, the client token and in OAuth mode the OAuth client's
# REST_OAUTH_BASIC_B64, into the project's apply.env, with REST_ALLOW_HTTP=TRUE
# for the plain http of the compose project's ORDS
rest_install() {
  local out="${STEPS_DIR}/rest-install.out" token basic
  rest_run_installer "${out}" || return 1
  token="$(rest_install_value "${out}" REST_CLIENT_TOKEN)"
  [[ -n "${token}" ]] || { echo "the installer printed no REST_CLIENT_TOKEN, but this is a first install"; return 1; }
  env_file_set "${PROJECT_DIR}/apply.env" REST_CLIENT_TOKEN "${token}" || return 1
  if [[ ${CASE_REST_AUTH} == "oauth" ]]; then
    basic="$(rest_install_value "${out}" REST_OAUTH_BASIC_B64)"
    [[ -n "${basic}" ]] || { echo "the OAuth installer printed no REST_OAUTH_BASIC_B64"; return 1; }
    env_file_set "${PROJECT_DIR}/apply.env" REST_OAUTH_BASIC_B64 "${basic}" || return 1
  fi
  env_file_set "${PROJECT_DIR}/apply.env" REST_ALLOW_HTTP TRUE
}

# rest_access_token : an OAuth access token for the REST_OAUTH_BASIC_B64 of
# the instance's apply.env (client credentials); nothing in token-only mode
rest_access_token() {
  [[ ${CASE_REST_AUTH} == "oauth" ]] || return 0
  printf 'header = "Authorization: Basic %s"\n' "$(rest_env REST_OAUTH_BASIC_B64)" \
    | curl -sS --config - -X POST --data "grant_type=client_credentials" "$(rest_env REST_OAUTH_TOKEN_URL)" \
    | jq -r '.access_token // empty'
}

# rest_bearer : sets REST_BEARER in OAuth mode, fails without an access token
rest_bearer() {
  REST_BEARER=""
  [[ ${CASE_REST_AUTH} == "oauth" ]] || return 0
  REST_BEARER="$(rest_access_token)"
  [[ -n "${REST_BEARER}" ]] || { echo "no OAuth access token for the REST_OAUTH_BASIC_B64 of apply.env"; return 1; }
}

# REST: the AQ queue table that schema clearing cannot drop (ORA-24005, see
# lib/drop_all.sql); never part of the fixture
REST_QUEUE_TABLE="HARNESS_QT"

# rest_create_queue_table : grants EXECUTE ON DBMS_AQADM to the app schema (as
# SYSTEM), which then creates the queue table in its own schema, after
# dropping one an earlier run left behind
rest_create_queue_table() {
  echo "--- grant execute on dbms_aqadm to ${CASE_APP}"
  sql_as_system <<SQL || return 1
whenever sqlerror exit failure
grant execute on dbms_aqadm to ${CASE_APP};
exit
SQL
  rest_drop_queue_table || return 1
  echo "--- queue table ${REST_QUEUE_TABLE} in ${CASE_APP}"
  sqlplus -s -L "$(app_connect)" <<SQL
whenever sqlerror exit failure
set feedback off
begin
  dbms_aqadm.create_queue_table(queue_table => '${REST_QUEUE_TABLE}', queue_payload_type => 'RAW');
end;
/
exit
SQL
}

# rest_drop_queue_table : drops the queue table, if it is there, as the app
# schema (dbms_aqadm, force: with its queues)
rest_drop_queue_table() {
  echo "--- drop queue table ${REST_QUEUE_TABLE}, if it exists"
  sqlplus -s -L "$(app_connect)" <<SQL
whenever sqlerror exit failure
set feedback off
begin
  for q in (select queue_table from user_queue_tables where queue_table = '${REST_QUEUE_TABLE}') loop
    dbms_aqadm.drop_queue_table(queue_table => q.queue_table, force => true);
  end loop;
end;
/
exit
SQL
}

# rest_queue_table_left : the objects of the queue table (and its AQ$
# objects) still in the app schema, as SYSTEM sees them
rest_queue_table_left() {
  count_as_system "select count(*) from dba_objects
   where owner = upper('${CASE_APP}') and object_name like '%${REST_QUEUE_TABLE}%'"
}

#########################################
# SINGLE x SQLNET (#68, docs/adr/0007)

# the user named like the schema folder: in a leftover 3.3.x proxy setup the
# schema, which DB_APP_USER may connect through to
single_folder_user() {
  echo "${CASE_PROJECT}" | tr '[:lower:]' '[:upper:]'
}

# single_drop_folder_user : drops the user named like the schema folder, if
# it exists; refuses when it is DB_APP_USER itself
single_drop_folder_user() {
  local user app_user
  user="$(single_folder_user)"
  app_user="$(echo "${CASE_APP_USER}" | tr '[:lower:]' '[:upper:]')"
  [[ "${user}" != "${app_user}" ]] || { echo "the schema folder ${CASE_PROJECT} is DB_APP_USER, not a label: nothing to drop"; return 1; }
  echo "--- drop user ${user}, if it exists"
  sql_as_system <<SQL
whenever sqlerror exit failure
begin
  for u in (select username from dba_users where username = '${user}') loop
    execute immediate 'drop user "' || u.username || '" cascade';
  end loop;
end;
/
exit
SQL
}

# single_app_objects : the number of objects of DB_APP_USER and the newest
# DDL among them; a deployment changes it
single_app_objects() {
  count_as_system "select count(*) || '/' || to_char(max(last_ddl_time), 'YYYYMMDDHH24MISS')
  from dba_objects where owner = upper('${CASE_APP_USER}')"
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
    if [[ ${CASE_CONN} == "REST" ]]; then
      # the OAuth client's REST_OAUTH_BASIC_B64 and the client token come
      # from the rest_compile install below
      local url_stem
      url_stem="$(rest_ords_base)/$(rest_alias)"
      export wiz_rest_app_schema="${CASE_APP}" \
             wiz_rest_sql_url="${url_stem}/dbflow/deploy" \
             wiz_rest_oauth_token_url="${url_stem}/oauth/token" \
             wiz_rest_oauth_basic_b64="" \
             wiz_rest_uses_oauth="$([[ ${CASE_REST_AUTH} == "oauth" ]] && echo TRUE || echo FALSE)"
    fi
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
    # ORDS keeps pooled sessions in the schema of an earlier REST run, and a
    # connected user cannot be dropped (ORA-01940)
    [[ ${CASE_CONN} == "REST" ]] && { kill_app_sessions || return 1; }
  fi
  echo "--- setup.sh --install ${force[*]}"
  if [[ ${CASE_CONN} == "REST" ]]; then
    # setup.sh --install is SQLNET only: here the DBA's part of a REST target
    # (schema, workspace) comes from the project's own db/_setup, through
    # SQL*Net with the environment overriding apply.env (docs/adr/0002)
    echo "--- (REST project: as CONN_MODE=SQLNET from the environment)"
    (
      export CONN_MODE=SQLNET DB_TNS="${DB_TNS}" DB_ADMIN_USER=sys DB_ADMIN_PWD="${DB_SYS_PWD}" \
             DB_APP_USER="${CASE_APP_USER}" DB_APP_PWD="${APP_PWD}"
      in_project bash .dbFlow/setup.sh --install "${force[@]}"
    ) || return 1
  else
    in_project bash .dbFlow/setup.sh --install "${force[@]}" || return 1
  fi
  check_workspace_installed || return 1
  ords_enable_app_schema || return 1
  if [[ ${CASE_CONN} == "REST" ]]; then
    rest_install || return 1
  fi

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

# REST: the negative checks (#71). Each request but the first must be
# rejected with exactly the expected status; the first, with the right
# credentials, shows the others are not rejected for another reason.
step_rest_negative() {
  local token answers="${STEPS_DIR}/7-answers" payload failed=0
  token="$(rest_env REST_CLIENT_TOKEN)"
  mkdir -p "${answers}" || return 1
  payload="${answers}/payload.sql"
  printf 'begin null; end;\n/\n' > "${payload}"
  rest_bearer || return 1

  rest_expect_status "GET compile with the client token" 200 \
    rest_request "${token}" - "${answers}/get-ok.json" GET compile || return 1
  rest_expect_status "GET compile with a wrong client token" 401 \
    rest_request "$(printf '%064d' 0)" - "${answers}/get-wrong.json" GET compile || failed=1
  rest_expect_status "GET compile with the client token and more" 401 \
    rest_request "wrong-${token}" - "${answers}/get-longer.json" GET compile || failed=1
  rest_expect_status "GET compile without a client token" 401 \
    rest_request - - "${answers}/get-missing.json" GET compile || failed=1
  rest_expect_status "POST compile with a wrong client token" 401 \
    rest_request "wrong-${token}" "${payload}" "${answers}/post-wrong.json" POST compile \
      "Content-Type: text/plain" "file-name: harness_wrong_token.sql" || failed=1
  rest_expect_status "POST compile without a client token" 401 \
    rest_request - "${payload}" "${answers}/post-missing.json" POST compile \
      "Content-Type: text/plain" "file-name: harness_missing_token.sql" || failed=1
  # a 400 counts only with the rejection of import_target in rest_compile.pkb
  rest_expect_status "impapp with another target-workspace" 400 \
    rest_request "${token}" "${payload}" "${answers}/impapp-workspace.json" POST impapp \
      "Content-Type: text/plain" "target-app-id: ${CASE_APP_ID}" "target-workspace: not_${CASE_WORKSPACE}" \
    && rest_expect_message "impapp with another target-workspace" "${answers}/impapp-workspace.json" \
      "target_workspace not_${CASE_WORKSPACE} is not allowed" || failed=1
  rest_expect_status "impapp with another target-schema" 400 \
    rest_request "${token}" "${payload}" "${answers}/impapp-schema.json" POST impapp \
      "Content-Type: text/plain" "target-app-id: ${CASE_APP_ID}" "target-schema: not_${CASE_APP}" \
    && rest_expect_message "impapp with another target-schema" "${answers}/impapp-schema.json" \
      "target_schema not_${CASE_APP} is not allowed" || failed=1
  return "${failed}"
}

# REST: the utPLSQL suite rest_compile_test, installed in the app schema only
# for this step (never by the installer) and always dropped afterwards, also
# when its compile or run stopped sqlplus early. Its output goes to
# 8-utplsql.out, not into the step log: the suite's test names quote errors
# (ORA-24344) that the pass rule would match. The suite's own summary decides.
step_rest_utplsql() {
  local out="${STEPS_DIR}/8-utplsql.out" rc drop_rc
  echo "--- rest_compile_test as ${CASE_APP}, output in ${out#"${WORK}/"}"
  sqlplus -s -L "$(app_connect)" > "${out}" 2>&1 <<SQL
whenever sqlerror exit failure
set serveroutput on size unlimited linesize 4000 pagesize 0 feedback off
@/dbflow/scripts/setup/rest_compile/rest_compile_test.pks
@/dbflow/scripts/setup/rest_compile/rest_compile_test.pkb
whenever sqlerror continue
exec ut.run('rest_compile_test', a_color_console => false)
exit
SQL
  rc=$?
  rest_drop_utplsql_suite
  drop_rc=$?
  if ! utplsql_passed "${out}"; then
    grep -v -E '\[[0-9.]+ sec\]$' "${out}" | tail -n 60
    return 1
  fi
  [[ ${rc} -eq 0 ]] || { echo "sqlplus exited ${rc}"; tail -n 20 "${out}"; return 1; }
  [[ ${drop_rc} -eq 0 ]] || return 1
}

# rest_drop_utplsql_suite : drops rest_compile_test from the app schema, if it
# is there (a compile that failed early may have left nothing, or only a spec);
# its output goes to the step log, so a failing drop fails the step
rest_drop_utplsql_suite() {
  echo "--- drop package rest_compile_test"
  sqlplus -s -L "$(app_connect)" <<'SQL'
whenever sqlerror exit failure
set feedback off
begin
  execute immediate 'drop package rest_compile_test';
exception
  when others then
    if sqlcode != -4043 then  -- -4043: the package does not exist
      raise;
    end if;
end;
/
exit
SQL
}

# REST: an upgrade (GLOSSARY.md: Upgrade) re-runs the installer over the
# installation; it keeps the client token and the OAuth client, so the
# credentials in apply.env still work, and GET compile reports the api_level
# of the submodule's rest_compile.pks
step_rest_upgrade() {
  local out="${STEPS_DIR}/9-upgrade.out" token expected level answer="${STEPS_DIR}/9-health.json"
  rest_run_installer "${out}" || return 1
  if [[ -n "$(rest_install_value "${out}" REST_CLIENT_TOKEN)" ]]; then
    echo "the upgrade printed a new REST_CLIENT_TOKEN, it must keep the token"
    return 1
  fi
  grep -q '^# REST_CLIENT_TOKEN unchanged' "${out}" || { echo "the upgrade did not say the client token is unchanged"; return 1; }
  if [[ ${CASE_REST_AUTH} == "oauth" && "$(rest_install_value "${out}" REST_OAUTH_BASIC_B64)" != "$(rest_env REST_OAUTH_BASIC_B64)" ]]; then
    echo "the upgrade printed another REST_OAUTH_BASIC_B64: the OAuth client was not kept"
    return 1
  fi

  echo "--- the credentials of apply.env after the upgrade"
  token="$(rest_env REST_CLIENT_TOKEN)"
  rest_bearer || return 1
  rest_expect_status "GET compile with the old credentials" 200 \
    rest_request "${token}" - "${answer}" GET compile || return 1
  expected="$(rest_pks_api_level /dbflow/scripts/setup/rest_compile/rest_compile.pks)"
  level="$(rest_api_level "${answer}")"
  if [[ -z "${expected}" || "${level}" != "${expected}" ]]; then
    echo "GET compile reports api_level ${level:-none}, rest_compile.pks declares ${expected:-none}: $(cat "${answer}")"
    return 1
  fi
  echo "ok   - GET compile reports api_level ${level}"
}

# REST: schema clearing that fails (#68). An AQ queue table in the app schema
# makes lib/drop_all.sql stop with ORA-24005, so apply.sh --init with
# CLEAR_SCHEMA_ON_INIT=YES must fail; the queue table is dropped afterwards,
# however the apply ended. Prints "schema clearing failed with <ORA-n>" when
# the apply failed in schema clearing and the queue table is gone (main
# expects ORA-24005).
step_rest_drop_all() {
  local out="${STEPS_DIR}/10-apply.out" rc error left
  if ! rest_create_queue_table; then
    rest_drop_queue_table
    return 1
  fi
  echo "--- CLEAR_SCHEMA_ON_INIT=YES apply.sh --init --version 2.0.0, output in ${out#"${WORK}/"}"
  CLEAR_SCHEMA_ON_INIT=YES in_instance bash .dbFlow/apply.sh --init --version 2.0.0 > "${out}" 2>&1
  rc=$?
  cat "${out}"
  rest_drop_queue_table || { echo "the queue table ${REST_QUEUE_TABLE} could not be dropped"; return 1; }
  echo "--- revoke execute on dbms_aqadm from ${CASE_APP}"
  sql_as_system <<SQL || return 1
whenever sqlerror exit failure
revoke execute on dbms_aqadm from ${CASE_APP};
exit
SQL
  left="$(rest_queue_table_left)"
  [[ "${left}" == "0" ]] || { echo "${left} objects of the queue table ${REST_QUEUE_TABLE} are left in ${CASE_APP}"; return 1; }
  [[ ${rc} -ne 0 ]] || return 0
  error="$(deploy_log_clearing_error "${out}")"
  [[ -n "${error}" ]] || { echo "apply.sh exited ${rc}, but not in schema clearing"; return 1; }
  echo "schema clearing failed with ${error}"
  return 1
}

# REST token-only: the underscore canary (#67). The case talks to ORDS
# through the nginx of the compose profile cdn; a request with only the legacy
# file_name header must arrive without it (rest_compile echoes file_name
# null), one with file-name with it. This proves the proxy really drops
# underscore headers as a CDN does, so steps 2-10 ran behind such a proxy.
step_rest_canary() {
  echo "--- the canary through $(rest_env REST_SQL_URL)"
  rest_canary "${STEPS_DIR}/13-answers" "$(rest_env REST_CLIENT_TOKEN)"
}

# SINGLE x SQLNET: a leftover proxy setup (docs/adr/0007, #68). A user named
# like the schema folder with a proxy grant to DB_APP_USER must stop apply.sh
# (an init with clearing, which would change every object) and exec-sql.sh (a
# create table) with exit 2 before any step: DB_APP_USER's objects stay as
# they are and the table is not created. The user is dropped afterwards.
step_single_leftover_proxy() {
  local user before after out failed=0 canary="HARNESS_PROXY_CANARY"
  user="$(single_folder_user)"
  single_drop_folder_user || return 1
  echo "--- leftover proxy setup: user ${user}, grant connect through ${CASE_APP_USER}"
  if ! sql_as_system <<SQL
whenever sqlerror exit failure
create user ${user} no authentication;
alter user ${user} grant connect through ${CASE_APP_USER};
exit
SQL
  then
    single_drop_folder_user
    return 1
  fi
  before="$(single_app_objects)"

  out="${STEPS_DIR}/11-apply.out"
  echo "--- CLEAR_SCHEMA_ON_INIT=YES apply.sh --init --version 2.0.0"
  CLEAR_SCHEMA_ON_INIT=YES in_instance bash .dbFlow/apply.sh --init --version 2.0.0 > "${out}" 2>&1
  single_preflight_stopped apply.sh "$?" "${out}" "${user}" || { cat "${out}"; failed=1; }

  out="${STEPS_DIR}/11-exec-sql.out"
  echo "--- exec-sql.sh ${CASE_PROJECT} \"create table ${canary} ...\""
  in_instance bash .dbFlow/exec-sql.sh "${CASE_PROJECT}" "create table ${canary} (x number);" > "${out}" 2>&1
  single_preflight_stopped exec-sql.sh "$?" "${out}" "${user}" || { cat "${out}"; failed=1; }

  after="$(single_app_objects)"
  if [[ -z "${before}" || "${before}" != "${after}" ]]; then
    echo "FAIL - the objects of ${CASE_APP_USER} changed (count/newest DDL): ${before:-none} -> ${after:-none}"
    failed=1
  fi
  if [[ "$(count_as_system "select count(*) from dba_tables where table_name = '${canary}'")" != "0" ]]; then
    echo "FAIL - exec-sql.sh created ${canary}, dropping it"
    failed=1
    sql_as_system <<SQL
begin
  for t in (select owner, table_name from dba_tables where table_name = '${canary}') loop
    execute immediate 'drop table "' || t.owner || '"."' || t.table_name || '" purge';
  end loop;
end;
/
exit
SQL
  fi
  single_drop_folder_user || failed=1
  return "${failed}"
}

# SINGLE x SQLNET: a schema password is ignored (docs/adr/0007, #68). With
# DBFLOW_<folder>_PWD=wrong exported, apply.sh --init (with clearing) still
# deploys as DB_APP_USER and exec-sql.sh connects as DB_APP_USER.
step_single_schema_pwd_ignored() {
  local var="DBFLOW_${CASE_PROJECT}_PWD" out app_user
  app_user="$(echo "${CASE_APP_USER}" | tr '[:lower:]' '[:upper:]')"
  echo "--- ${var}=wrong CLEAR_SCHEMA_ON_INIT=YES apply.sh --init --version 2.0.0"
  (
    export "${var}=wrong"
    CLEAR_SCHEMA_ON_INIT=YES in_instance bash .dbFlow/apply.sh --init --version 2.0.0
  ) || return 1
  run_checks v2 || return 1
  echo "--- ${var}=wrong exec-sql.sh ${CASE_PROJECT}: the user it connects as"
  out="$(export "${var}=wrong"; in_instance bash .dbFlow/exec-sql.sh "${CASE_PROJECT}" "select 'CONNECTED_AS:' || user from dual;" 2>&1)" \
    || { echo "${out}"; return 1; }
  echo "${out}"
  grep -Eq "CONNECTED_AS:${app_user}[[:space:]]*$" <<< "${out}" || { echo "exec-sql.sh did not connect as ${app_user}"; return 1; }
}

#########################################

main() {
  log "Test case ${CASE}: ${CASE_MODE} x ${CASE_CONN} x ${CASE_SQLCLI}, project ${CASE_PROJECT}, workspace ${CASE_WORKSPACE}"
  if [[ ${CASE_CONN} == "REST" ]] && ! rest_install_script "${CASE_REST_AUTH}" > /dev/null; then
    exit 1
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
  if [[ ${CASE_CONN} == "REST" ]]; then
    assert_next 7 "REST: wrong or missing client token gets 401, impapp target mismatch gets 400" ok \
      "${STEPS_DIR}/7-rest-negative.log" step_rest_negative || rc=1
    assert_next 8 "REST: utPLSQL suite rest_compile_test" ok "${STEPS_DIR}/8-rest-utplsql.log" step_rest_utplsql || rc=1
    assert_next 9 "REST: upgrade keeps the client token and the OAuth client, GET compile reports the api_level" ok \
      "${STEPS_DIR}/9-rest-upgrade.log" step_rest_upgrade || rc=1
    assert_next 10 "REST: apply --init with CLEAR_SCHEMA_ON_INIT=YES must fail in schema clearing with ORA-24005 (AQ queue table)" \
      "fail:^schema clearing failed with ORA-24005$" "${STEPS_DIR}/10-rest-drop-all.log" step_rest_drop_all || rc=1
    if [[ ${CASE_REST_AUTH} == "token" ]]; then
      assert_next 13 "REST token-only: through the cdn proxy the file_name header is dropped, file-name arrives (canary)" ok \
        "${STEPS_DIR}/13-rest-canary.log" step_rest_canary || rc=1
    fi
  fi
  if [[ ${CASE_MODE} == "SINGLE" && ${CASE_CONN} == "SQLNET" ]]; then
    assert_next 11 "SINGLE: a leftover proxy setup stops apply.sh and exec-sql.sh with exit 2 before any step" ok \
      "${STEPS_DIR}/11-single-leftover-proxy.log" step_single_leftover_proxy || rc=1
    assert_next 12 "SINGLE: DBFLOW_<folder>_PWD is ignored, apply --init and exec-sql.sh connect as DB_APP_USER" ok \
      "${STEPS_DIR}/12-single-schema-pwd.log" step_single_schema_pwd_ignored || rc=1
  fi

  echo "--- ${CASE}: ${ASSERT_RESULTS[*]}"
  return "${rc}"
}

main
