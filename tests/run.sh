#!/usr/bin/env bash
# Docker test harness of dbFlow (#70, decided on #45): runs test cases
# (GLOSSARY.md: Test case) against the paired test images (docs/adr/0006).
#
#   tests/run.sh <case>               one test case, e.g. single-sqlnet-sqlplus
#   tests/run.sh <case>,<case>,...    these test cases, in this order
#   tests/run.sh --smoke | smoke      the cases with SMOKE=YES (smoke run)
#   tests/run.sh --all | all          every case in tests/cases/ (full matrix)
#   tests/run.sh --list <selection>   only print the selected cases
#   tests/run.sh --host <selection>   the same cases and steps with dbFlow on
#                                     the host (#79, tests/lib/host.sh)
#
# Needs only Docker (with compose) and bash, also the bash 3.2 of macOS: the
# steps themselves run in the runner container (tests/lib/case.sh). With
# --host they run on the host, against the DB, ORDS and nginx of the compose
# project through ports published on 127.0.0.1 (compose.host.yml); a
# preflight first checks the host's tools (host_missing_tools) and exits 1,
# naming what is missing, before anything starts. A host run ends with the
# summary for the sign-off (host_summary), also written to
# <HARNESS_OUT>/host-summary.md. One DB
# serves every case of a run. Exits 0 when no case failed and at least one
# passed, 1 when one failed, 2 on a usage error, and 77 when every selected
# case was skipped, so a run that tested nothing does not pass in CI.
# A failed case, a stack that did not start and a run stopped by SIGINT or
# SIGTERM (CI's step timeout, a cancel) each leave failure folders with the
# compose logs, written before the stack is removed.
#
# Environment:
#   IMAGE_PREFIX     image name prefix, default ghcr.io/maikmichel/dbflow-test-;
#                    dbflow-test- for images built with tests/images/build.sh
#   HARNESS_OUT      failure folders go to <HARNESS_OUT>/<case>, default tests/out
#   HARNESS_PROJECT  compose project name, default dbflow-harness
#   HARNESS_KEEP=YES leave the containers running after the run (reused, and
#                    left running, by the next run)
#   DB_TIMEOUT       seconds to wait for the DB to become healthy, default 900
#   HARNESS_WORK     --host: the cases' work folders, default
#                    ${TMPDIR:-/tmp}/dbflow-harness-host (in the runner: /work)

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CASES_DIR="${TESTS_DIR}/cases"

# shellcheck source=lib/common.sh
source "${TESTS_DIR}/lib/common.sh"
# shellcheck source=lib/host.sh
source "${TESTS_DIR}/lib/host.sh"

HOST_RUN=NO

usage() {
  echo "usage: $0 [--list] [--host] <case>[,<case>...] | --smoke | --all"
  echo "       $0 --help"
  echo
  echo "test cases:"
  all_cases | sed 's/^/  /'
}

# every case in tests/cases/, sorted
all_cases() {
  local file
  for file in "${CASES_DIR}"/*.env; do
    [[ -f "${file}" ]] && basename "${file}" .env
  done | LC_ALL=C sort
}

# select_cases <selection> : prints the selected cases, one per line;
# returns 2 (and prints nothing) for an unknown case
select_cases() {
  local selection=$1 name selected="" unknown=""
  case "${selection}" in
    --all|all) all_cases; return 0 ;;
    --smoke|smoke)
      for name in $(all_cases); do
        [[ "$(case_value "${CASES_DIR}/${name}.env" SMOKE)" == "YES" ]] && echo "${name}"
      done
      return 0
      ;;
  esac

  local IFS=,
  for name in ${selection}; do
    if [[ ! "${name}" =~ ^[a-z0-9-]+$ || ! -f "${CASES_DIR}/${name}.env" ]]; then
      unknown="${unknown} ${name}"
    elif [[ ",${selected}," != *",${name},"* ]]; then
      selected="${selected:+${selected},}${name}"
    fi
  done
  if [[ -z "${selected}" || -n "${unknown}" ]]; then
    echo "run.sh: unknown test case:${unknown:- (none given)}" >&2
    echo "run.sh: known test cases: $(all_cases | tr '\n' ' ')" >&2
    return 2
  fi
  echo "${selected}" | tr ',' '\n'
}

#########################################
# Docker

# always with the profile cdn, so down also removes the nginx of a token-only
# case; up starts only the services it is given. The nginx image's tag comes
# from tests/nginx/nginx.env, not versions.env (which belongs to the test
# images), through the environment: docker-compose 1.x takes one --env-file.
compose() {
  local files=(--file "${TESTS_DIR}/compose.yml")
  [[ ${HOST_RUN} == "YES" ]] && files+=(--file "${TESTS_DIR}/compose.host.yml")
  NGINX_TAG="$(case_value "${TESTS_DIR}/nginx/nginx.env" NGINX_TAG)" \
  "${COMPOSE[@]}" --project-name "${HARNESS_PROJECT}" --env-file "${TESTS_DIR}/versions.env" \
    "${files[@]}" --profile cdn "$@"
}

# host_port <service> <port> : 127.0.0.1:<published port> of the service's
# port (compose.host.yml); fails when it publishes none, as in a stack a run
# without --host started
host_port() {
  local published
  published="$(compose port "$1" "$2" 2>/dev/null | tail -n 1)"
  published="${published##*:}"
  if [[ ! "${published}" =~ ^[0-9]+$ ]]; then
    echo "run.sh: the $1 of ${HARNESS_PROJECT} publishes no port $2: it was started without --host." >&2
    echo "run.sh: remove it (${COMPOSE[*]} --project-name ${HARNESS_PROJECT} down) or set another HARNESS_PROJECT" >&2
    return 1
  fi
  echo "127.0.0.1:${published}"
}

# host_endpoints <case>... : the DB, ORDS and (token-only) nginx as the host
# reaches them, exported for case.sh
host_endpoints() {
  local db ords cdn=""
  db="$(host_port db 1521)" || return 1
  ords="$(host_port ords 8080)" || return 1
  if needs_cdn "$@"; then
    cdn="$(host_port nginx 80)" || return 1
  fi
  export HARNESS_DB_TNS="${db}/FREEPDB1" HARNESS_ORDS_URL="http://${ords}/ords"
  [[ -z "${cdn}" ]] || export HARNESS_CDN_URL="http://${cdn}/ords"
  log "Host run: DB ${HARNESS_DB_TNS}, ORDS ${HARNESS_ORDS_URL}${cdn:+, cdn proxy ${HARNESS_CDN_URL}}"
}

# needs_cdn <case>... : 0 if one of the cases is a token-only REST case, which
# talks to ORDS through the nginx of the profile cdn (tests/nginx, #67)
needs_cdn() {
  local name
  for name in "$@"; do
    [[ "$(case_value "${CASES_DIR}/${name}.env" REST_AUTH)" == "token" ]] && return 0
  done
  return 1
}

find_compose() {
  if docker compose version > /dev/null 2>&1; then
    COMPOSE=(docker compose)
  elif command -v docker-compose > /dev/null 2>&1; then
    COMPOSE=(docker-compose)
  else
    echo "run.sh: needs Docker with compose (docker compose or docker-compose)" >&2
    return 1
  fi
}

# service_running <service> : whether its container runs; works with
# docker compose and docker-compose 1.x (which has no `ps --status`)
service_running() {
  local container
  container="$(compose ps -q "$1" 2>/dev/null | head -n 1)"
  [[ -n "${container}" && "$(docker inspect -f '{{.State.Running}}' "${container}" 2>/dev/null)" == "true" ]]
}

# start_stack <case>... : starts db, runner and ords unless they run already,
# and nginx for a token-only case; waits for the DB.
# The run owns (and stop_stack removes) the stack only when db was not running.
# In a stack it does not own, it owns the nginx it started (STARTED_NGINX):
# stop_stack removes that one and keeps the rest.
start_stack() {
  local health="" svc missing="" services="db runner"
  # on the host the steps need no runner
  [[ ${HOST_RUN} == "YES" ]] && services="db"
  for svc in ${services}; do
    service_running "${svc}" || missing="${missing:+${missing} }${svc}"
  done
  if service_running db; then
    STARTED_STACK=NO
  else
    STARTED_STACK=YES
  fi

  if [[ -z "${missing}" ]]; then
    log "Reusing the running containers of ${HARNESS_PROJECT}"
  else
    [[ ${STARTED_STACK} == "NO" ]] && log "Reusing the running db of ${HARNESS_PROJECT}"
    log "Starting ${missing} (${IMAGE_PREFIX}*:$(case_value "${TESTS_DIR}/versions.env" TEST_IMAGES_TAG))"
    # shellcheck disable=SC2086 # missing is a list of service names
    compose up -d ${missing} || return 1
  fi

  log "Waiting for the DB health check"
  local container
  container="$(compose ps -q db)"
  for _ in $(seq "$(( ${DB_TIMEOUT:-900} / 5 ))"); do
    health="$(docker inspect -f '{{.State.Health.Status}}' "${container}" 2>/dev/null)"
    [[ "${health}" == "healthy" ]] && break
    [[ "$(docker inspect -f '{{.State.Running}}' "${container}" 2>/dev/null)" == "true" ]] || break
    sleep 5
  done
  if [[ "${health}" != "healthy" ]]; then
    echo "run.sh: the DB did not become healthy (${health:-not running})" >&2
    compose logs --no-color --tail 50 db >&2
    return 1
  fi

  # ORDS starts once the DB is open, so its pool comes up at the first try
  compose up -d ords || return 1
  STARTED_NGINX=NO
  if needs_cdn "$@" && ! service_running nginx; then
    STARTED_NGINX=YES
    compose up -d nginx || return 1
  fi
  [[ ${HOST_RUN} == "YES" ]] || return 0
  host_endpoints "$@"
}

stop_stack() {
  if [[ "${HARNESS_KEEP:-}" == "YES" ]]; then
    log "HARNESS_KEEP=YES: leaving the containers of ${HARNESS_PROJECT} running"
  elif [[ "${STARTED_STACK:-NO}" == "YES" ]]; then
    log "Removing the containers of ${HARNESS_PROJECT}"
    compose down --volumes --timeout 30 > /dev/null 2>&1
  else
    if [[ "${STARTED_NGINX:-NO}" == "YES" ]]; then
      log "Removing the nginx this run started"
      compose rm -s -f nginx > /dev/null 2>&1
    fi
    log "Leaving the containers of ${HARNESS_PROJECT} running, they ran before this run"
  fi
}

# failure_folder <case> [<note>] : writes the compose logs (and the note, as
# run.txt) to <HARNESS_OUT>/<case> and prints the folder's contents. Called
# before stop_stack removes the containers, so CI can upload the logs.
failure_folder() {
  local name=$1 note=${2:-}
  mkdir -p "${HARNESS_OUT}/${name}"
  [[ -z "${note}" ]] || echo "${note}" > "${HARNESS_OUT}/${name}/run.txt"
  compose logs --no-color --timestamps > "${HARNESS_OUT}/${name}/compose.log" 2>&1
  echo "failure folder: ${HARNESS_OUT}/${name} ($(ls -m "${HARNESS_OUT}/${name}"))"
}

# run_case <case> : runs its steps in the runner; on failure the runner has
# copied the work folder (or, if case.sh ended before it set one up,
# case-exit.txt) to <HARNESS_OUT>/<case>, the compose logs go next to it, and
# the folder's contents are printed.
# Returns 0 (pass), 1 (fail) or 77 (skipped).
run_case() {
  local name=$1 rc
  rm -rf "${HARNESS_OUT:?}/${name}"
  if [[ ${HOST_RUN} == "YES" ]]; then
    # the bash first on the PATH runs case.sh and, through it, dbFlow
    HARNESS_HOST_RUN=YES HARNESS_DBFLOW="$(cd "${TESTS_DIR}/.." && pwd)" HARNESS_CASE_OUT="${HARNESS_OUT}" \
      DB_SYS_PWD="$(case_value "${TESTS_DIR}/versions.env" DB_SYS_PWD)" \
      bash "${TESTS_DIR}/lib/case.sh" "${name}" < /dev/null
  else
    compose exec -T runner bash /dbflow/tests/lib/case.sh "${name}" < /dev/null
  fi
  rc=$?
  if [[ ${rc} -ne 0 && ${rc} -ne 77 ]]; then
    failure_folder "${name}"
    [[ ${rc} -eq 1 ]] || rc=1
  fi
  return "${rc}"
}

# stopped <signal> <exit code> : the run was stopped (in CI: the step's
# timeout or a cancel) while starting the stack or running a case. The cases
# in RUNNING get their failure folder before the EXIT trap removes the stack.
stopped() {
  local name
  trap - INT TERM
  echo "run.sh: stopped by SIG$1" >&2
  for name in ${RUNNING:-}; do
    failure_folder "${name}" "the run was stopped by SIG$1 (in CI: the step timeout or a cancel) while this case ran"
  done
  exit "$2"
}

# host_os : the OS and its version (sw_vers on macOS) and uname -a
host_os() {
  if command -v sw_vers > /dev/null 2>&1; then
    echo "$(sw_vers -productName) $(sw_vers -productVersion) ($(sw_vers -buildVersion)); $(uname -a)"
  else
    uname -a
  fi
}

# host_sha : the commit of this checkout, and whether it has local changes
host_sha() {
  local sha
  sha="$(git -C "${TESTS_DIR}/.." rev-parse HEAD 2>/dev/null)"
  [[ -z "$(git -C "${TESTS_DIR}/.." status --porcelain 2>/dev/null)" ]] || sha="${sha} (with uncommitted changes)"
  echo "${sha:-unknown}"
}

main() {
  local list_only=NO selection
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --list) list_only=YES; shift ;;
      --host) HOST_RUN=YES; shift ;;
      *) break ;;
    esac
  done
  case "${1:-}" in
    -h|--help) usage; return 0 ;;
    "") usage >&2; return 2 ;;
    -*) case "$1" in --smoke|--all) ;; *) echo "run.sh: unknown option $1" >&2; usage >&2; return 2 ;; esac ;;
  esac
  if [[ $# -ne 1 ]]; then
    echo "run.sh: give one selection; join several cases with commas" >&2
    usage >&2
    return 2
  fi

  selection="$(select_cases "$1")" || return 2
  if [[ ${list_only} == "YES" ]]; then
    echo "${selection}"
    return 0
  fi

  local name
  if [[ ${HOST_RUN} == "YES" ]]; then
    local missing files=""
    for name in ${selection}; do files="${files} ${CASES_DIR}/${name}.env"; done
    # shellcheck disable=SC2086 # a list of case files without spaces
    missing="$(host_missing_tools ${files})"
    if [[ -n "${missing}" ]]; then
      echo "run.sh: --host: missing on this host: $(echo ${missing})" >&2
      echo "run.sh: a host run needs rsync, curl, jq, zip, git, sqlplus and the cases' SQL client (tests/README.md)" >&2
      return 1
    fi
    HARNESS_WORK=${HARNESS_WORK:-${TMPDIR:-/tmp}/dbflow-harness-host}
    mkdir -p "${HARNESS_WORK}"
    HARNESS_WORK="$(cd "${HARNESS_WORK}" && pwd)"
    export HARNESS_WORK
  fi

  IMAGE_PREFIX=${IMAGE_PREFIX:-${DEFAULT_IMAGE_PREFIX}}
  HARNESS_PROJECT=${HARNESS_PROJECT:-dbflow-harness}
  HARNESS_OUT=${HARNESS_OUT:-${TESTS_DIR}/out}
  mkdir -p "${HARNESS_OUT}"
  HARNESS_OUT="$(cd "${HARNESS_OUT}" && pwd)"
  HOST_UID="$(id -u)"
  HOST_GID="$(id -g)"
  export IMAGE_PREFIX HARNESS_OUT HOST_UID HOST_GID

  find_compose || return 1
  trap stop_stack EXIT
  trap 'stopped INT 130' INT
  trap 'stopped TERM 143' TERM
  RUNNING=${selection}
  # shellcheck disable=SC2086 # selection is a list of case names
  if ! start_stack ${selection}; then
    # no case ran: each selected case gets a failure folder with the logs
    for name in ${selection}; do
      rm -rf "${HARNESS_OUT:?}/${name}"
      failure_folder "${name}" "the stack did not start, the case did not run"
    done
    RUNNING=""
    return 1
  fi

  local rc results="" failed=0 passed=0
  for name in ${selection}; do
    log "Test case ${name}"
    RUNNING=${name}
    run_case "${name}"
    rc=$?
    RUNNING=""
    case ${rc} in
      0)  results="${results}PASS ${name}\n"; passed=1 ;;
      77) results="${results}SKIP ${name}\n" ;;
      *)  results="${results}FAIL ${name}\n"; failed=1 ;;
    esac
  done

  echo
  log "Summary"
  printf "%b" "${results}"
  if [[ ${HOST_RUN} == "YES" ]]; then
    echo
    # shellcheck disable=SC2086 # selection is a list of case names
    host_summary "${HARNESS_WORK}" "$(host_sha)" "$(host_os)" "$(bash --version | head -n 1)" \
      "$(date -u '+%Y-%m-%d %H:%M UTC')" ${selection} | tee "${HARNESS_OUT}/host-summary.md"
  fi
  if [[ ${failed} -eq 0 && ${passed} -eq 0 ]]; then
    echo "no test case ran: every selected case was skipped"
    return 77
  fi
  return "${failed}"
}

main "$@"
