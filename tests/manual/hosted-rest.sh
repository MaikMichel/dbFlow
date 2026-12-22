#!/usr/bin/env bash
# The hosted run (#67; GLOSSARY.md: Hosted run): the REST test steps against
# a token-only rest_compile installation that dbFlow does not control, such
# as oracleapex.com, with nothing but the privileges of its workspace schema.
# A manual release step, never part of the full matrix.
#
#   tests/manual/hosted-rest.sh --i-own-this-workspace <case-file>
#
# The case file is yours (tests/manual/hosted.env.example shows its keys);
# keep it out of git: tests/manual/*.env is ignored, and it never goes into
# tests/cases/. It is read, never sourced: comments and KEY=value lines with
# plain values only (no $, no command substitution). It CLEARS THE SCHEMA (apply.sh --init with
# CLEAR_SCHEMA_ON_INIT=YES), so the run refuses to start without
# --i-own-this-workspace.
#
# In this order:
#   1. scripts/setup/rest_compile/test_endpoints.sh
#   2. the underscore canary (rest_canary, tests/lib/rest.sh), with the
#      browser headers apply.sh sends, as the APEX version query
#   3. a user-agent probe: the canary's file-name request (POST compile)
#      with an honest dbFlow/<version> user agent and with the browser
#      headers apply.sh sends, reporting whether each passes the WAF (HTTP 200)
#   4. steps 1-5 of SINGLE x REST x token-only on fixture v1/v2 (step 1
#      generates the project only, rest_compile is installed already; step 2
#      clears the schema first), each fixture version's checks.sql run
#      through REST (POST compile)
#   5. the summary for the release checklist: commit SHA, instance host,
#      APEX version and date, PASS/FAIL per judged check (test_endpoints.sh,
#      steps 1-5), the canary and the user-agent probe as informational (#76)
# Nothing beyond the schema's own privileges: no AQ step (10), no ADR 0007
# checks (11, 12), no utPLSQL or upgrade step.
#
# Needs bash (3.2 too), git, curl, jq, unzip and the dbFlow checkout this
# script is in. The run's folder (project, instance, step logs, answers,
# summary.md) is kept: HOSTED_WORK, a folder that does not exist yet or is
# empty and is outside any git repository, default a new temporary folder.
# The run never deletes a folder. On exit it removes the client token from
# the apply.env files it wrote and names any file there that still holds it.
#
# Exits 0 when every judged check passed, 1 when one failed, 2 on a usage
# error (also without --i-own-this-workspace, before any request).

set -o nounset -o pipefail

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DBFLOW_DIR="$(cd "${TESTS_DIR}/.." && pwd)"
# the keys of the case file, each read into H_<KEY>: required, then optional
HOSTED_KEYS="REST_SQL_URL REST_CLIENT_TOKEN WORKSPACE SCHEMA APP_ID"
HOSTED_OPTIONAL_KEYS="PROJECT REST_ALLOW_HTTP REST_PROXY"

usage() {
  cat <<'EOF'
usage: tests/manual/hosted-rest.sh --i-own-this-workspace <case-file>

Runs test_endpoints.sh, the underscore canary, a user-agent probe and steps
1-5 of SINGLE x REST x token-only against the instance of <case-file>
(keys: see tests/manual/hosted.env.example) and prints a summary for the
release checklist. It clears the schema of <case-file>.
EOF
}

guard=NO
case_file=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --i-own-this-workspace) guard=YES ;;
    -*) echo "hosted-rest.sh: unknown option $1" >&2; usage >&2; exit 2 ;;
    *)
      [[ -z "${case_file}" ]] || { echo "hosted-rest.sh: give one case file" >&2; exit 2; }
      case_file=$1
      ;;
  esac
  shift
done

if [[ ${guard} != "YES" ]]; then
  echo "hosted-rest.sh: this run clears the schema of the case file (apply.sh --init with CLEAR_SCHEMA_ON_INIT=YES)." >&2
  echo "hosted-rest.sh: run it only against a workspace and schema you own, with --i-own-this-workspace." >&2
  exit 2
fi
if [[ -z "${case_file}" ]]; then
  usage >&2
  exit 2
fi
if [[ ! -f "${case_file}" ]]; then
  echo "hosted-rest.sh: no case file ${case_file}" >&2
  exit 2
fi
case_file="$(cd "$(dirname "${case_file}")" && pwd)/$(basename "${case_file}")"

# shellcheck source=../lib/common.sh
source "${TESTS_DIR}/lib/common.sh"
# shellcheck source=../lib/assert.sh
source "${TESTS_DIR}/lib/assert.sh"
# shellcheck source=../lib/fixture.sh
source "${TESTS_DIR}/lib/fixture.sh"
# shellcheck source=../lib/deploy_log.sh
source "${TESTS_DIR}/lib/deploy_log.sh"
# shellcheck source=../lib/rest.sh
source "${TESTS_DIR}/lib/rest.sh"
# shellcheck source=../lib/steps.sh
source "${TESTS_DIR}/lib/steps.sh"
# shellcheck source=../lib/hosted.sh
source "${TESTS_DIR}/lib/hosted.sh"

# the case file is read, never sourced (docs/adr/0008, hosted_case_check);
# REST_CLIENT_TOKEN may come from the environment instead, so it need not be
# written down
if ! hosted_case_check "${case_file}"; then
  echo "hosted-rest.sh: ${case_file} may only hold comments and KEY=value lines with plain values (see tests/manual/hosted.env.example)" >&2
  exit 2
fi
for key in ${HOSTED_KEYS} ${HOSTED_OPTIONAL_KEYS}; do
  printf -v "H_${key}" '%s' "$(hosted_case_value "${case_file}" "${key}")"
done
H_REST_SQL_URL="${H_REST_SQL_URL%/}"
H_REST_CLIENT_TOKEN="${REST_CLIENT_TOKEN:-${H_REST_CLIENT_TOKEN}}"
H_PROJECT="${H_PROJECT:-hosted}"

missing=""
for key in ${HOSTED_KEYS}; do
  value="H_${key}"
  [[ -n "${!value}" ]] || missing="${missing} ${key}"
done
if [[ -n "${missing}" ]]; then
  echo "hosted-rest.sh: ${case_file} does not set:${missing}" >&2
  exit 2
fi
for cmd in git curl jq unzip; do
  command -v "${cmd}" > /dev/null 2>&1 || { echo "hosted-rest.sh: needs ${cmd}" >&2; exit 2; }
done

# the run's folder: HOSTED_WORK, a new or an empty folder outside git (it
# holds the client token), or a new temporary one; the run never deletes it
if [[ -n "${HOSTED_WORK:-}" ]]; then
  hosted_work_check "${HOSTED_WORK}" || exit 2
  WORK="${HOSTED_WORK}"
else
  WORK="$(mktemp -d "${TMPDIR:-/tmp}/dbflow-hosted.XXXXXX")" || exit 2
fi
mkdir -p "${WORK}/steps" || exit 2
WORK="$(cd "${WORK}" && pwd)"

# on exit, the client token is taken out of the apply.env files the run
# wrote, and any file of the run's folder that still holds it is named
forget_token() {
  local files
  hosted_remove_token "${WORK}/project/apply.env" "${WORK}/instance/apply.env"
  files="$(hosted_files_holding "${H_REST_CLIENT_TOKEN}" "${WORK}")"
  echo "the client token was removed from ${WORK}/project/apply.env and ${WORK}/instance/apply.env" >&2
  if [[ -n "${files}" ]]; then
    echo "these files of the run's folder still hold the client token, delete them or the folder when done:" >&2
    echo "${files}" | sed 's/^/  /' >&2
  fi
}
trap forget_token EXIT
PROJECT_DIR="${WORK}/project"
INSTANCE_DIR="${WORK}/instance"
STEPS_DIR="${WORK}/steps"
RESULTS="${WORK}/results"
: > "${RESULTS}"

# the hosted target as a test case of SINGLE x REST x token-only, for the
# fixture renderer (tests/lib/fixture.sh)
CASE_FILE="${WORK}/case.env"
cat > "${CASE_FILE}" <<EOF
PROJECT=${H_PROJECT}
PROJECT_MODE=SINGLE
CONN_MODE=REST
REST_AUTH=token
SQLCLI=sqlplus
DB_APP_USER=${H_SCHEMA}
WORKSPACE=${H_WORKSPACE}
APP_ID=${H_APP_ID}
EOF
CASE_SCHEMA_LIST="$(fixture_schemas "${CASE_FILE}")" || exit 2
read -r CASE_DATA CASE_LOGIC CASE_APP <<< "${CASE_SCHEMA_LIST}"

# git in the generated project, without any user config
export GIT_AUTHOR_NAME="dbFlow hosted run" GIT_AUTHOR_EMAIL="hosted@dbflow.invalid"
export GIT_COMMITTER_NAME="${GIT_AUTHOR_NAME}" GIT_COMMITTER_EMAIL="${GIT_AUTHOR_EMAIL}"
export GIT_CONFIG_GLOBAL="${WORK}/gitconfig"
unset DBFLOW_JENKINS CLEAR_SCHEMA_ON_INIT

# record <judged|info> <pass|fail> <label>
record() {
  echo "$1|$2|$3" >> "${RESULTS}"
}

#########################################
# 1. test_endpoints.sh

run_test_endpoints() {
  log "test_endpoints.sh against ${H_REST_SQL_URL}"
  (
    cd "${WORK}" || exit 2
    export REST_SQL_URL="${H_REST_SQL_URL}" REST_CLIENT_TOKEN="${H_REST_CLIENT_TOKEN}" REST_USES_OAUTH=FALSE
    [[ -n "${H_REST_ALLOW_HTTP}" ]] && export REST_ALLOW_HTTP="${H_REST_ALLOW_HTTP}"
    [[ -n "${H_REST_PROXY}" ]] && export REST_PROXY="${H_REST_PROXY}"
    bash "${DBFLOW_DIR}/scripts/setup/rest_compile/test_endpoints.sh" < /dev/null
  ) > "${STEPS_DIR}/0-test-endpoints.log" 2>&1
  local rc=$?
  tail -n 1 "${STEPS_DIR}/0-test-endpoints.log"
  if [[ ${rc} -eq 0 ]]; then
    record judged pass "test_endpoints.sh"
  else
    grep '^not ok' "${STEPS_DIR}/0-test-endpoints.log"
    record judged fail "test_endpoints.sh (exit ${rc}, see steps/0-test-endpoints.log)"
  fi
}

#########################################
# 2. the canary, 3. the user-agent probe, and the APEX version: requests of
# their own, against an apply.env with only REST_SQL_URL, REST_ALLOW_HTTP and
# REST_PROXY of the case file (rest_request honours both)

probe_env() {
  INSTANCE_DIR="${WORK}/probe"
  mkdir -p "${INSTANCE_DIR}" || return 1
  : > "${INSTANCE_DIR}/apply.env" || return 1
  env_file_set "${INSTANCE_DIR}/apply.env" REST_SQL_URL "${H_REST_SQL_URL}" || return 1
  [[ -z "${H_REST_ALLOW_HTTP}" ]] || env_file_set "${INSTANCE_DIR}/apply.env" REST_ALLOW_HTTP "${H_REST_ALLOW_HTTP}" || return 1
  [[ -z "${H_REST_PROXY}" ]] || env_file_set "${INSTANCE_DIR}/apply.env" REST_PROXY "${H_REST_PROXY}"
}

# browser_headers : sets the array BROWSER_HEADERS to the browser headers
# rest_curl in lib.sh sends (hosted_browser_headers). Akamai in front of
# oracleapex.com resets a request with curl's user agent, so the canary and
# the APEX query send them too (#146)
browser_headers() {
  local header
  BROWSER_HEADERS=()
  while IFS= read -r header; do
    [[ -n "${header}" ]] && BROWSER_HEADERS+=("${header}")
  done <<EOF
$(hosted_browser_headers "${DBFLOW_DIR}/lib.sh")
EOF
}

run_canary() {
  local out="${STEPS_DIR}/0-canary.log"
  log "the underscore canary (with the browser headers)"
  browser_headers
  rest_canary "${WORK}/answers" "${H_REST_CLIENT_TOKEN}" ${BROWSER_HEADERS[@]+"${BROWSER_HEADERS[@]}"} > "${out}" 2>&1
  local rc=$?
  grep -E '^(ok|FAIL)' "${out}"
  if [[ ${rc} -eq 0 ]]; then
    record info pass "underscore canary: the legacy file_name header was dropped, file-name arrived"
  else
    record info fail "underscore canary: $(grep -E '^FAIL' "${out}" | sed 's/^FAIL - //' | tr '\n' ' ' | sed 's/ $//')"
  fi
}

# ua_probe <label> <answer> <header>... : the canary's file-name request
# (POST compile, rest_canary_request) with these headers added
ua_probe() {
  local label=$1 answer=$2 status
  shift 2
  status="$(rest_canary_request "${WORK}/answers" "${H_REST_CLIENT_TOKEN}" "${answer}" file-name "$@")"
  if [[ "${status}" == "200" && "$(rest_json_field "${answer}" success)" == "true" ]]; then
    echo "ok   - ${label}: HTTP ${status}, passed"
    record info pass "${label}: HTTP ${status}, passed"
  else
    echo "FAIL - ${label}: HTTP ${status:-none}, blocked"
    record info fail "${label}: HTTP ${status:-none}, blocked"
  fi
}

run_ua_probe() {
  local version
  version="$(hosted_dbflow_version "${DBFLOW_DIR}/CHANGELOG.md")"
  log "the user-agent probe"
  mkdir -p "${WORK}/answers"
  ua_probe "user agent dbFlow/${version}" "${WORK}/answers/ua-dbflow.json" "User-Agent: dbFlow/${version}"
  browser_headers
  ua_probe "browser headers (as apply.sh sends them)" "${WORK}/answers/ua-browser.json" ${BROWSER_HEADERS[@]+"${BROWSER_HEADERS[@]}"}
}

apex_version() {
  local payload="${WORK}/answers/apex-version.sql"
  mkdir -p "${WORK}/answers"
  printf '%s\n' "${HOSTED_APEX_PROBE}" > "${payload}"
  browser_headers
  rest_request "${H_REST_CLIENT_TOKEN}" "${payload}" "${WORK}/answers/apex-version.json" POST compile \
    "Content-Type: text/plain" "file-name: dbflow_apex_version.sql" ${BROWSER_HEADERS[@]+"${BROWSER_HEADERS[@]}"} > /dev/null
  hosted_apex_version_of "${WORK}/answers/apex-version.json"
}

#########################################
# 4. steps 1-5 (steps 2-5: tests/lib/steps.sh)

# step 1: the project of SINGLE x REST x token-only, for the hosted
# installation (no setup.sh --install: schema, workspace and rest_compile
# exist); the client token and the case file's REST_ALLOW_HTTP and REST_PROXY
# go into apply.env
step_generate() {
  mkdir -p "${PROJECT_DIR}" "${INSTANCE_DIR}" || return 1
  git init -q "${PROJECT_DIR}" || return 1
  git -C "${PROJECT_DIR}" checkout -q -b develop || return 1
  ln -s "${DBFLOW_DIR}" "${PROJECT_DIR}/.dbFlow" || return 1

  echo "--- setup.sh -g ${H_PROJECT} -w (REST, token-only, ${H_REST_SQL_URL})"
  (
    export wiz_project_mode=SINGLE wiz_conn_mode=REST \
           wiz_build_branch=build wiz_create_changelogs=N wiz_depot_path=_depot \
           wiz_stage=develop wiz_sqlcli=sqlplus wiz_logpath=_log \
           wiz_clear_schema_on_init=NO \
           wiz_db_app_user="${H_SCHEMA}" \
           wiz_rest_workspace="${H_WORKSPACE}" wiz_rest_app_schema="${H_SCHEMA}" \
           wiz_rest_sql_url="${H_REST_SQL_URL}" \
           wiz_rest_oauth_token_url="${H_REST_SQL_URL%/dbflow/deploy}/oauth/token" \
           wiz_rest_oauth_basic_b64="" wiz_rest_uses_oauth=FALSE
    in_project bash .dbFlow/setup.sh -g "${H_PROJECT}" -w
  ) || return 1

  # SINGLE names the workspace after the project; the hosted one has its own name
  env_file_set "${PROJECT_DIR}/build.env" WORKSPACE "${H_WORKSPACE}" || return 1
  env_file_set "${PROJECT_DIR}/apply.env" REST_CLIENT_TOKEN "${H_REST_CLIENT_TOKEN}" || return 1
  [[ -z "${H_REST_ALLOW_HTTP}" ]] || env_file_set "${PROJECT_DIR}/apply.env" REST_ALLOW_HTTP "${H_REST_ALLOW_HTTP}" || return 1
  [[ -z "${H_REST_PROXY}" ]] || env_file_set "${PROJECT_DIR}/apply.env" REST_PROXY "${H_REST_PROXY}" || return 1

  # the instance gets the environment, the depot stays in the project
  cp "${PROJECT_DIR}/build.env" "${PROJECT_DIR}/apply.env" "${INSTANCE_DIR}/" || return 1
  env_file_set "${INSTANCE_DIR}/apply.env" DEPOT_PATH ../project/_depot || return 1
  ln -s "${DBFLOW_DIR}" "${INSTANCE_DIR}/.dbFlow" || return 1

  # apply.env holds the client token: never committed
  echo "apply.env" >> "${PROJECT_DIR}/.gitignore"
  commit_all "generated ${H_PROJECT}"
}

# run_checks <version> : the fixture version's checks.sql through REST (POST
# compile), as the schema, with the browser headers; it must answer HTTP 200
# with success:true
run_checks() {
  local script="${STEPS_DIR}/checks-$1.sql" answer="${STEPS_DIR}/checks-$1.json" status
  echo "--- checks.sql of fixture $1, through REST"
  hosted_checks_script "$(fixture_checks "$1")" \
    "${CASE_DATA}" "${CASE_LOGIC}" "${CASE_APP}" "${H_APP_ID}" "${H_WORKSPACE}" > "${script}" || return 1
  browser_headers
  status="$(rest_request "$(rest_env REST_CLIENT_TOKEN)" "${script}" "${answer}" POST compile \
    "Content-Type: text/plain" "file-name: checks_$1.sql" ${BROWSER_HEADERS[@]+"${BROWSER_HEADERS[@]}"})"
  if [[ "${status}" == "200" && "$(rest_json_field "${answer}" success)" == "true" ]]; then
    echo "checks of fixture $1 passed"
    return 0
  fi
  echo "checks of fixture $1 failed: HTTP ${status:-none}: $(rest_json_field "${answer}" message)"
  return 1
}

run_steps() {
  INSTANCE_DIR="${WORK}/instance"
  export ASSERT_LOG_DIRS="${PROJECT_DIR} ${INSTANCE_DIR}"
  STEP_INIT_CLEARING=YES
  log "steps 1-5 against ${H_SCHEMA} in workspace ${H_WORKSPACE}"
  assert_next 1 "generate the project (SINGLE x REST x token-only)" ok "${STEPS_DIR}/1-generate.log" step_generate
  assert_next 2 "fixture v1: init build and apply --init, schema cleared first" ok "${STEPS_DIR}/2-v1-init.log" step_init
  assert_next 3 "fixture v2: patch build and apply --patch" ok "${STEPS_DIR}/3-v2-patch.log" step_patch
  assert_next 4 "apply --init without CLEAR_SCHEMA_ON_INIT must fail with ORA-00955 from T_ITEM" \
    "fail:^ORA-00955 raised by db/[^/]+/tables/t_item\.sql$" \
    "${STEPS_DIR}/4-init-without-clearing.log" step_init_without_clearing
  assert_next 5 "apply --init with CLEAR_SCHEMA_ON_INIT=YES" ok "${STEPS_DIR}/5-init-with-clearing.log" step_init_with_clearing

  local result id title verdict
  for result in ${ASSERT_RESULTS[@]+"${ASSERT_RESULTS[@]}"}; do
    id="$(echo "${result}" | cut -d: -f2)"
    title="$(echo "${result}" | cut -d: -f3-)"
    case "${result}" in
      ok:*) verdict=pass ;;
      SKIP:*) verdict=fail; title="${title} (skipped: an earlier step failed)" ;;
      *) verdict=fail ;;
    esac
    record judged "${verdict}" "step ${id}: ${title}"
  done
}

#########################################
# 5. the summary

main() {
  local sha host apex rc
  log "Hosted run against ${H_REST_SQL_URL}, schema ${H_SCHEMA}, workspace ${H_WORKSPACE}, APP_ID ${H_APP_ID}; folder ${WORK}"

  run_test_endpoints
  probe_env || exit 1
  run_canary
  run_ua_probe
  apex="$(apex_version)"
  run_steps

  sha="$(git -C "${DBFLOW_DIR}" rev-parse HEAD 2> /dev/null)"
  [[ -z "$(git -C "${DBFLOW_DIR}" status --porcelain 2> /dev/null)" ]] || sha="${sha} (with uncommitted changes)"
  host="$(hosted_host "${H_REST_SQL_URL}")"
  echo
  hosted_summary "${RESULTS}" "${sha:-unknown}" "${host}" "${apex}" "$(date -u +%Y-%m-%d)" \
    "$(hosted_dbflow_version "${DBFLOW_DIR}/CHANGELOG.md")" | tee "${WORK}/summary.md"
  rc=${PIPESTATUS[0]}
  echo
  echo "the run's folder: ${WORK} (summary.md, steps/, project/, instance/)"
  return "${rc}"
}

main
