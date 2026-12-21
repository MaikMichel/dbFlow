#!/usr/bin/env bash
# Steps 2-5 of a test case (GLOSSARY.md: Test case), shared by
# tests/lib/case.sh and the hosted run (tests/manual/hosted-rest.sh, #67):
# fixture v1 init, fixture v2 patch, init without and init with schema
# clearing. Each returns non-zero on the first failing command.
#
# The caller sets PROJECT_DIR (the generated git project, .dbFlow linked),
# INSTANCE_DIR (where apply.sh runs), WORK, CASE_FILE (for the fixture
# renderer), sources tests/lib/fixture.sh and tests/lib/deploy_log.sh, and
# defines run_checks <version>, which runs the fixture version's checks.sql
# against the deployed schemas (case.sh with sqlplus, the hosted run through
# REST).
#
# Works with bash 3.2 too.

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

# step 2: fixture v1, init build and apply; on the empty schemas of a test
# case without schema clearing, with STEP_INIT_CLEARING=YES (the hosted run,
# whose schema holds rest_compile and maybe an earlier run) with it
step_init() {
  render_fixture v1 || return 1
  git -C "${PROJECT_DIR}" tag v1 || return 1
  echo "--- build.sh --init --version 1.0.0"
  in_project bash .dbFlow/build.sh --init --version 1.0.0 || return 1
  if [[ "${STEP_INIT_CLEARING:-NO}" == "YES" ]]; then
    echo "--- CLEAR_SCHEMA_ON_INIT=YES apply.sh --init --version 1.0.0"
    CLEAR_SCHEMA_ON_INIT=YES in_instance bash .dbFlow/apply.sh --init --version 1.0.0 || return 1
  else
    echo "--- apply.sh --init --version 1.0.0"
    in_instance bash .dbFlow/apply.sh --init --version 1.0.0 || return 1
  fi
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

# step 3: fixture v2, patch build and apply
step_patch() {
  render_fixture v2 || return 1
  echo "--- build.sh --patch --version 2.0.0 --start v1"
  in_project bash .dbFlow/build.sh --patch --version 2.0.0 --start v1 || return 1
  echo "--- apply.sh --patch --version 2.0.0"
  in_instance bash .dbFlow/apply.sh --patch --version 2.0.0 || return 1
  check_patch_log v2 || return 1
  run_checks v2
}

# step 4, must fail: the build must work, the apply must stop on ORA-00955; prints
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

# step 5: init with schema clearing
step_init_with_clearing() {
  echo "--- CLEAR_SCHEMA_ON_INIT=YES apply.sh --init --version 2.0.0"
  CLEAR_SCHEMA_ON_INIT=YES in_instance bash .dbFlow/apply.sh --init --version 2.0.0 || return 1
  run_checks v2
}
