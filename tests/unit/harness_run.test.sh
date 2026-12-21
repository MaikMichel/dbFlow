#!/usr/bin/env bash
# Unit tests for the argument handling of the Docker test harness (#70):
# which test cases `tests/run.sh <case> | --smoke | --all | <list>` selects,
# checked through `--list`, which prints the selection and starts nothing.
# Also checks the case files themselves (tests/cases/*.env) and, with stubbed
# docker/docker-compose commands, when a run reuses or removes the containers.
# No database and no Docker needed.
#
#   bash tests/unit/harness_run.test.sh

DBFLOW_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
RUN="${DBFLOW_DIR}/tests/run.sh"
CASES_DIR="${DBFLOW_DIR}/tests/cases"

failures=0
passes=0

pass() { passes=$((passes + 1)); echo "ok   - $1"; }
fail() { failures=$((failures + 1)); echo "FAIL - $1"; if [[ -n "${2:-}" ]]; then echo "       $2"; fi; }

assert_eq() {
  local name=$1 expected=$2 actual=$3
  if [[ "${expected}" == "${actual}" ]]; then pass "${name}"; else fail "${name}" "expected '${expected}', got '${actual}'"; fi
}

assert_ne() {
  local name=$1 unexpected=$2 actual=$3
  if [[ "${unexpected}" != "${actual}" ]]; then pass "${name}"; else fail "${name}" "did not expect '${unexpected}'"; fi
}

# list <args>... : runs run.sh --list <args>, sets $out (stdout, one case per line) and $rc
list() {
  out="$(bash "${RUN}" --list "$@" 2>/dev/null)"
  rc=$?
}

# shellcheck source=../lib/common.sh
source "${DBFLOW_DIR}/tests/lib/common.sh"

# value of KEY in a test case's file
value() {
  case_value "${CASES_DIR}/$1.env" "$2"
}

ALL_CASES="flex-sqlnet-sql
flex-sqlnet-sqlplus
multi-sqlnet-sql
multi-sqlnet-sqlplus
single-rest-oauth
single-rest-token
single-sqlnet-sql
single-sqlnet-sqlplus"

#########################################
# case selection
#########################################

list --all
assert_eq "--all exits 0" "0" "${rc}"
assert_eq "--all selects every test case, sorted" "${ALL_CASES}" "${out}"

list --smoke
assert_eq "--smoke exits 0" "0" "${rc}"
assert_eq "--smoke selects the SMOKE=YES cases" "single-rest-token
single-sqlnet-sqlplus" "${out}"

list single-sqlnet-sql
assert_eq "one case name selects that case" "single-sqlnet-sql" "${out}"

list multi-sqlnet-sql,single-sqlnet-sqlplus
assert_eq "a comma-separated list selects those cases, in the given order" "multi-sqlnet-sql
single-sqlnet-sqlplus" "${out}"

list smoke
assert_eq "'smoke' without dashes works like --smoke (workflow_dispatch value)" "single-rest-token
single-sqlnet-sqlplus" "${out}"

list all
assert_eq "'all' without dashes works like --all" "${ALL_CASES}" "${out}"

list single-sqlnet-sqlplus,single-sqlnet-sqlplus
assert_eq "a case listed twice runs once" "single-sqlnet-sqlplus" "${out}"

list no-such-case
assert_eq "an unknown case exits 2" "2" "${rc}"
assert_eq "an unknown case selects nothing" "" "${out}"

list single-sqlnet-sql,no-such-case
assert_eq "an unknown case in a list exits 2" "2" "${rc}"

list ../versions
assert_eq "a path is no case name" "2" "${rc}"

out="$(bash "${RUN}" 2>&1)"
rc=$?
assert_eq "no argument exits 2" "2" "${rc}"
[[ "${out}" == *"usage"* ]] && pass "no argument prints the usage" || fail "no argument prints the usage" "${out}"

out="$(bash "${RUN}" --help 2>&1)"
rc=$?
assert_eq "--help exits 0" "0" "${rc}"

out="$(bash "${RUN}" --bogus 2>&1)"
rc=$?
assert_eq "an unknown option exits 2" "2" "${rc}"

out="$(bash "${RUN}" single-sqlnet-sql multi-sqlnet-sql 2>&1)"
rc=$?
assert_eq "more than one argument exits 2 (use a comma-separated list)" "2" "${rc}"

#########################################
# case files
#########################################

projects=()
workspaces=()
for file in "${CASES_DIR}"/*.env; do
  name="$(basename "${file}" .env)"
  bad="$(grep -Ev -e '^#' -e '^$' -e '^[A-Z_]+=[^ "'"'"']*$' "${file}" 2>&1)"
  assert_eq "${name}: plain KEY=value lines only" "" "${bad}"
  for key in PROJECT PROJECT_MODE CONN_MODE SQLCLI DB_APP_USER WORKSPACE APP_ID SMOKE; do
    [[ -n "$(value "${name}" "${key}")" ]] || fail "${name}: sets ${key}"
  done
  project="$(value "${name}" PROJECT)"
  projects+=( "${project}" )
  workspaces+=( "$(value "${name}" WORKSPACE)" )

  mode="$(value "${name}" PROJECT_MODE)"
  conn="$(value "${name}" CONN_MODE)"
  cli="$(value "${name}" SQLCLI)"
  # the schema folders follow from the project mode (tests/lib/fixture.sh)
  assert_eq "${name}: no SCHEMAS, the fixture renderer derives them" "" "$(value "${name}" SCHEMAS)"
  # SINGLE and MULTI: dbFlow names the workspace after the project, so the
  # case must expect it; FLEX: the harness creates it
  if [[ ${mode} != "FLEX" ]]; then
    assert_eq "${name}: ${mode} has the workspace <PROJECT>" "${project}" "$(value "${name}" WORKSPACE)"
  fi
  # SINGLE x SQLNET: a label folder (docs/adr/0007, #68), DB_APP_USER is not
  # the project; SINGLE x REST: the app schema is the project
  if [[ ${mode} == "SINGLE" && ${conn} == "SQLNET" ]]; then
    assert_eq "${name}: SINGLE x SQLNET deploys as <PROJECT>_depl (label folder)" "${project}_depl" "$(value "${name}" DB_APP_USER)"
  elif [[ ${mode} == "SINGLE" ]]; then
    assert_eq "${name}: SINGLE x REST deploys as <PROJECT>" "${project}" "$(value "${name}" DB_APP_USER)"
  fi
  expected_name="$(echo "${mode}"| tr '[:upper:]' '[:lower:]')-$(echo "${conn}" | tr '[:upper:]' '[:lower:]')"
  if [[ ${conn} == "REST" ]]; then
    expected_name+="-$(value "${name}" REST_AUTH)"
  else
    expected_name+="-${cli}"
  fi
  assert_eq "${name}: the file name matches mode, connection and client/auth" "${expected_name}" "${name}"
done
dupes="$(printf '%s\n' "${projects[@]}" | sort | uniq -d)"
assert_eq "every case has its own project name" "" "${dupes}"
dupes="$(printf '%s\n' "${workspaces[@]}" | sort | uniq -d)"
assert_eq "every case has its own workspace" "" "${dupes}"

app_ids="$(for f in "${CASES_DIR}"/*.env; do sed -n 's/^APP_ID=//p' "${f}"; done | sort | uniq -d)"
assert_eq "every case has its own APP_ID" "" "${app_ids}"

assert_eq "only single-sqlnet-sqlplus runs release.sh" "single-sqlnet-sqlplus" \
  "$(grep -l '^RELEASE=YES' "${CASES_DIR}"/*.env | xargs -n 1 basename | sed 's/\.env$//')"

#########################################
# reusing the containers (stubbed docker and docker-compose)
#########################################

STUB_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/harness_run.XXXXXX")"
trap 'rm -rf "${STUB_ROOT}"' EXIT

# a fake compose: containers in $STUB_STATE/existing, running ones in
# $STUB_STATE/running, every call logged to $STUB_STATE/calls. COMPOSE_FLAVOUR
# v1 rejects `ps --status` like docker-compose 1.x does. `exec` (a test case)
# exits with $STUB_CASE_RC, default 0 (pass); with STUB_CASE_SIGNAL it first
# sends that signal to run.sh, as a CI timeout or cancel does. `up` of a
# service in $STUB_UP_FAIL fails. `logs` prints "stub compose logs".
mkdir -p "${STUB_ROOT}/bin"
cat > "${STUB_ROOT}/bin/fake-compose" <<'STUB'
#!/usr/bin/env bash
state="${STUB_STATE}"
echo "compose $*" >> "${state}/calls"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --project-name|--env-file|--file|--profile) shift 2 ;;
    *) break ;;
  esac
done
cmd=$1; shift
case "${cmd}" in
  ps)
    if [[ "$*" == *"--status"* && "${COMPOSE_FLAVOUR}" == "v1" ]]; then
      echo "ps: unknown option --status" >&2; exit 1
    fi
    if [[ "$1" == "-q" ]]; then
      grep -qx "$2" "${state}/existing" && echo "cid-$2"
      exit 0
    fi
    [[ "$*" == *"--services"* ]] && cat "${state}/running"
    exit 0
    ;;
  up)
    for svc in "$@"; do
      [[ "${svc}" == -* ]] && continue
      [[ " ${STUB_UP_FAIL:-} " == *" ${svc} "* ]] && { echo "up: ${svc} failed" >&2; exit 1; }
      grep -qx "${svc}" "${state}/existing" || echo "${svc}" >> "${state}/existing"
      grep -qx "${svc}" "${state}/running" || echo "${svc}" >> "${state}/running"
    done
    ;;
  down) : > "${state}/running"; : > "${state}/existing" ;;
  rm)
    for svc in "$@"; do
      [[ "${svc}" == -* ]] && continue
      grep -vx "${svc}" "${state}/running" > "${state}/tmp"; mv "${state}/tmp" "${state}/running"
      grep -vx "${svc}" "${state}/existing" > "${state}/tmp"; mv "${state}/tmp" "${state}/existing"
    done
    ;;
  exec)
    [[ -n "${STUB_CASE_SIGNAL:-}" ]] && kill -s "${STUB_CASE_SIGNAL}" "${PPID}"
    exit "${STUB_CASE_RC:-0}"
    ;;
  logs) echo "stub compose logs" ;;
esac
exit 0
STUB
cat > "${STUB_ROOT}/bin/docker" <<'STUB'
#!/usr/bin/env bash
state="${STUB_STATE}"
case "$1" in
  compose)
    [[ "${COMPOSE_FLAVOUR}" == "v1" ]] && exit 1
    shift
    [[ "$1" == "version" ]] && exit 0
    exec fake-compose "$@"
    ;;
  inspect)
    format=$3; svc=${4#cid-}
    case "${format}" in
      *Health*) grep -qx "${svc}" "${state}/running" && echo healthy || echo unhealthy ;;
      *Running*) grep -qx "${svc}" "${state}/running" && echo true || echo false ;;
    esac
    ;;
esac
exit 0
STUB
cp "${STUB_ROOT}/bin/fake-compose" "${STUB_ROOT}/bin/docker-compose"
chmod +x "${STUB_ROOT}/bin/"*

# stub_run <flavour> <existing> <running> [env...] : runs one case
# (STUB_SELECTION, default single-sqlnet-sql) through run.sh against the stubs;
# sets $calls (the compose calls) and $rc
stub_run() {
  local flavour=$1 existing=$2 running=$3
  shift 3
  STUB_STATE="${STUB_ROOT}/state"
  rm -rf "${STUB_STATE}"
  mkdir -p "${STUB_STATE}"
  # shellcheck disable=SC2086 # lists of service names
  printf '%s\n' ${existing} > "${STUB_STATE}/existing"
  printf '%s\n' ${running} > "${STUB_STATE}/running"
  : > "${STUB_STATE}/calls"
  env PATH="${STUB_ROOT}/bin:${PATH}" STUB_STATE="${STUB_STATE}" COMPOSE_FLAVOUR="${flavour}" \
    HARNESS_OUT="${STUB_ROOT}/out" HARNESS_KEEP= DB_TIMEOUT=5 "$@" \
    bash "${RUN}" "${STUB_SELECTION:-single-sqlnet-sql}" > "${STUB_ROOT}/run.log" 2>&1
  rc=$?
  raw_calls="$(cat "${STUB_STATE}/calls")"
  calls="$(sed 's/ --project-name [^ ]* --env-file [^ ]* --file [^ ]*\( --profile [^ ]*\)*//' "${STUB_STATE}/calls")"
}

# assert_call <name> <yes|no> <pattern> : whether a compose call matches
assert_call() {
  local name=$1 want=$2 pattern=$3 got=no
  grep -Eq "${pattern}" <<< "${calls}" && got=yes
  assert_eq "${name}" "${want}" "${got}"
}

for flavour in v1 v2; do
  stub_run "${flavour}" "db runner ords" "db runner ords"
  assert_eq "${flavour}: a run on a running stack passes" "0" "${rc}"
  assert_call "${flavour}: a stack that ran before the run is kept" no '^compose down'

  stub_run "${flavour}" "db runner ords" "db ords"
  assert_eq "${flavour}: a run with a stopped runner passes" "0" "${rc}"
  assert_call "${flavour}: a stopped runner is started" yes '^compose up -d .*runner'
  assert_call "${flavour}: a running db is not started again" no '^compose up -d .*db'
  assert_call "${flavour}: with db running before the run, the stack is kept" no '^compose down'

  stub_run "${flavour}" "" ""
  assert_eq "${flavour}: a run on no stack passes" "0" "${rc}"
  assert_call "${flavour}: db and runner are started" yes '^compose up -d db runner'
  assert_call "${flavour}: a stack this run started is removed" yes '^compose down --volumes'

  stub_run "${flavour}" "db runner ords" ""
  assert_call "${flavour}: a stopped db is started" yes '^compose up -d db'
  assert_call "${flavour}: a stack whose db was stopped is removed" yes '^compose down --volumes'
done

#########################################
# the nginx of the compose profile cdn (#67): only for a token-only REST case
#########################################

for flavour in v1 v2; do
  STUB_SELECTION=single-rest-token
  stub_run "${flavour}" "" ""
  assert_eq "${flavour}: a token-only case passes" "0" "${rc}"
  assert_eq "${flavour}: a token-only case starts nginx, after ords" "ords nginx" \
    "$(grep -E '^compose up -d (ords|nginx)$' <<< "${calls}" | sed 's/.* //' | tr '\n' ' ' | sed 's/ $//')"
  STUB_SELECTION=single-rest-oauth,single-sqlnet-sql
  stub_run "${flavour}" "" ""
  assert_call "${flavour}: without a token-only case nginx is not started" no '^compose up -d .*nginx'
  STUB_SELECTION=single-sqlnet-sql,single-rest-token
  stub_run "${flavour}" "db runner ords nginx" "db runner ords"
  assert_call "${flavour}: a token-only case anywhere in the selection starts a stopped nginx" yes '^compose up -d nginx'
  assert_call "${flavour}: nginx started in a stack that ran before the run is removed again" yes '^compose rm -s -f nginx$'
  assert_call "${flavour}: the rest of that stack is kept" no '^compose (down|rm)( .*)? (db|runner|ords)( |$)'
  stub_run "${flavour}" "db runner ords nginx" "db runner ords nginx"
  assert_call "${flavour}: a running nginx is not started again" no '^compose up -d .*nginx'
  assert_call "${flavour}: and, as it ran before the run, kept" no '^compose (down|rm)'
  stub_run "${flavour}" "db runner ords" "db runner ords" HARNESS_KEEP=YES
  assert_call "${flavour}: HARNESS_KEEP=YES keeps the nginx the run started" no '^compose (down|rm)'
  STUB_SELECTION=single-rest-token
  stub_run "${flavour}" "" ""
  assert_call "${flavour}: in a stack the run owns, down removes nginx with the rest" yes '^compose down --volumes'
  assert_call "${flavour}: with no rm of its own" no '^compose rm'
  unset STUB_SELECTION
  assert_eq "${flavour}: every compose call has the profile cdn, so down removes nginx too" "" \
    "$(grep -v -- ' --profile cdn ' <<< "${raw_calls}")"
done

#########################################
# the exit code of a run: a run that tested nothing does not pass
#########################################

stub_run v2 "" "" STUB_CASE_RC=77
assert_eq "every case skipped: the run exits 77" "77" "${rc}"
grep -q "every selected case was skipped" "${STUB_ROOT}/run.log" && pass "every case skipped: the run says so" || fail "every case skipped: the run says so" "$(cat "${STUB_ROOT}/run.log")"

STUB_SELECTION=single-sqlnet-sql,single-sqlnet-sqlplus
stub_run v2 "" "" STUB_CASE_RC=77
assert_eq "several cases, all skipped: the run exits 77" "77" "${rc}"
unset STUB_SELECTION

stub_run v2 "" "" STUB_CASE_RC=1
assert_eq "a failed case: the run exits 1" "1" "${rc}"

stub_run v2 "" ""
assert_eq "a passed case: the run exits 0" "0" "${rc}"

#########################################
# a stack that does not come up still leaves a failure folder (CI uploads it)
#########################################

for flavour in v1 v2; do
  STUB_SELECTION=single-sqlnet-sql,single-sqlnet-sqlplus
  rm -rf "${STUB_ROOT}/out"
  stub_run "${flavour}" "" "" STUB_UP_FAIL=db
  assert_eq "${flavour}: the stack fails to start: the run exits 1" "1" "${rc}"
  for name in single-sqlnet-sql single-sqlnet-sqlplus; do
    assert_eq "${flavour}: the stack fails to start: ${name} gets compose.log" "stub compose logs" \
      "$(cat "${STUB_ROOT}/out/${name}/compose.log" 2>/dev/null)"
  done
  assert_eq "${flavour}: the compose logs are taken (once per case) before the stack is removed" "logs logs down" \
    "$(grep -Eo '^compose (logs|down)' <<< "${calls}" | sed 's/compose //' | tr '\n' ' ' | sed 's/ $//')"
  unset STUB_SELECTION
done

#########################################
# a run stopped by a signal (CI step timeout, cancel) still leaves the
# failure folder of the case it was running
#########################################

for signal in TERM INT; do
  STUB_SELECTION=single-sqlnet-sql,single-sqlnet-sqlplus
  rm -rf "${STUB_ROOT}/out"
  stub_run v2 "" "" STUB_CASE_SIGNAL="${signal}" STUB_CASE_RC=130
  assert_ne "SIG${signal}: the run does not pass" "0" "${rc}"
  assert_eq "SIG${signal}: the running case gets compose.log" "stub compose logs" \
    "$(cat "${STUB_ROOT}/out/single-sqlnet-sql/compose.log" 2>/dev/null)"
  grep -q "SIG${signal}" "${STUB_ROOT}/out/single-sqlnet-sql/run.txt" 2>/dev/null \
    && pass "SIG${signal}: run.txt says the run was stopped" \
    || fail "SIG${signal}: run.txt says the run was stopped" "$(cat "${STUB_ROOT}/out/single-sqlnet-sql/run.txt" 2>&1)"
  assert_eq "SIG${signal}: the next case does not start" "1" "$(grep -c '^compose exec' <<< "${calls}")"
  assert_eq "SIG${signal}: logs before the stack is removed" "logs down" \
    "$(grep -Eo '^compose (logs|down)' <<< "${calls}" | sed 's/compose //' | tr '\n' ' ' | sed 's/ $//')"
  unset STUB_SELECTION
done

#########################################
echo
echo "${passes} passed, ${failures} failed"
[[ ${failures} -eq 0 ]]
