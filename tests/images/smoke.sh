#!/usr/bin/env bash
# Smoke test of the paired test images (docs/adr/0006-prebuilt-paired-test-images.md):
# runs the DB, ORDS and runner images together on one Docker network, as the
# harness will, and checks the acceptance criteria of #69 against them.
#
#   tests/images/smoke.sh                       the images build.sh tags
#   tests/images/smoke.sh <db> <ords> <runner>  explicit image refs
#
# Without arguments the refs come from tests/images/build.sh, so IMAGE_PREFIX
# and TAG_SUFFIX work the same way here (CI: the per-arch images just built).
# Exits non-zero if any check fails. Removes its containers and network on exit.
#
# Environment:
#   DB_TIMEOUT    seconds to wait for the DB health check, default 900
#   ORDS_TIMEOUT  seconds to wait for ORDS to serve APEX, default 300

set -o errexit -o nounset -o pipefail

# shellcheck source=SCRIPTDIR/build.sh
source "$(dirname "${BASH_SOURCE[0]}")/build.sh"

if [[ $# -eq 3 ]]; then
  DB_IMAGE=$1 ORDS_IMAGE=$2 RUNNER_IMAGE=$3
elif [[ $# -eq 0 ]]; then
  DB_IMAGE="$(image_ref db)" ORDS_IMAGE="$(image_ref ords)" RUNNER_IMAGE="$(image_ref runner)"
else
  echo "usage: $0 [<db-image> <ords-image> <runner-image>]" >&2
  exit 2
fi

APEX_VERSION="$(pinned APEX_VERSION)"
ORDS_VERSION="$(pinned ORDS_VERSION)"
UTPLSQL_VERSION="$(pinned UTPLSQL_VERSION)"
DB_SYS_PWD="$(pinned DB_SYS_PWD)"

RUN_ID="dbflow-smoke-$$"
NETWORK="${RUN_ID}"
DB="${RUN_ID}-db"
ORDS="${RUN_ID}-ords"
RUNNER="${RUN_ID}-runner"
PDB_URL="//db:1521/FREEPDB1"

failures=0
passes=0
pass() { passes=$((passes + 1)); echo "ok   - $1"; }
fail() { failures=$((failures + 1)); echo "FAIL - $1"; if [[ -n "${2:-}" ]]; then echo "       $2"; fi; }
log() { echo "### $(date +%H:%M:%S) $*"; }

cleanup() {
  local rc=$?
  if [[ ${rc} -ne 0 || ${failures} -ne 0 ]]; then
    for container in "${DB}" "${ORDS}"; do
      echo "--- last log lines of ${container}"
      docker logs --tail 40 "${container}" 2>&1 || true
    done
  fi
  docker rm -f "${DB}" "${ORDS}" "${RUNNER}" > /dev/null 2>&1 || true
  docker network rm "${NETWORK}" > /dev/null 2>&1 || true
  exit "${rc}"
}
trap cleanup EXIT

# runs stdin as SQL in the runner: sqlplus_in <connect string>
sqlplus_in() {
  docker exec -i "${RUNNER}" sqlplus -s -L "$1"
}

# single value of a query or of a block's dbms_output, as SYS in FREEPDB1
sys_value() {
  sqlplus_in "sys/${DB_SYS_PWD}@${PDB_URL} as sysdba" <<SQL | tr -d '[:space:]'
set heading off feedback off pagesize 0 serveroutput on
whenever sqlerror exit failure
$1
exit
SQL
}

#########################################
log "Starting ${DB_IMAGE}, ${ORDS_IMAGE} and ${RUNNER_IMAGE}"
docker network create "${NETWORK}" > /dev/null
docker run -d --name "${DB}" --network "${NETWORK}" --network-alias db "${DB_IMAGE}" > /dev/null
docker run -d --name "${RUNNER}" --network "${NETWORK}" "${RUNNER_IMAGE}" sleep infinity > /dev/null

log "Waiting for the DB health check"
db_health=""
for _ in $(seq "$(( ${DB_TIMEOUT:-900} / 5 ))"); do
  db_health="$(docker inspect -f '{{.State.Health.Status}}' "${DB}")"
  [[ "${db_health}" == "healthy" ]] && break
  if [[ "$(docker inspect -f '{{.State.Running}}' "${DB}")" != "true" ]]; then break; fi
  sleep 5
done
if [[ "${db_health}" != "healthy" ]]; then
  fail "DB container becomes healthy" "health: ${db_health}"
  exit 1
fi
pass "DB container becomes healthy"

# ORDS starts once the DB is open, so its pool comes up at the first try
docker run -d --name "${ORDS}" --network "${NETWORK}" --network-alias ords "${ORDS_IMAGE}" > /dev/null

#########################################
log "DB: APEX, ORDS schema, utPLSQL"

apex="$(sys_value "select status||':'||version from dba_registry where comp_id = 'APEX';" || true)"
if [[ "${apex}" == "VALID:${APEX_VERSION}."* ]]; then
  pass "APEX ${APEX_VERSION} is installed and VALID (${apex#VALID:})"
else
  fail "APEX ${APEX_VERSION} is installed and VALID" "dba_registry: ${apex}"
fi

ords_schema="$(sys_value "select version from ords_metadata.ords_version;" || true)"
if [[ "${ords_schema}" == "${ORDS_VERSION}."* ]]; then
  pass "ORDS_METADATA is at ORDS ${ORDS_VERSION} (${ords_schema})"
else
  fail "ORDS_METADATA is at ORDS ${ORDS_VERSION}" "ords_metadata.ords_version: ${ords_schema}"
fi

# ut.version() of ut3.ut is invoker rights and SYS grants no INHERIT PRIVILEGES
# (ORA-06598); the definer-rights ut_utils holds the same version.
ords_user="$(sys_value "select account_status||':'||nvl(to_char(expiry_date, 'YYYY-MM-DD'), 'never') from dba_users where username = 'ORDS_PUBLIC_USER';" || true)"
if [[ "${ords_user}" == "OPEN:never" ]]; then
  pass "ORDS_PUBLIC_USER is open and its password never expires"
else
  fail "ORDS_PUBLIC_USER is open and its password never expires" "account_status:expiry_date ${ords_user}"
fi

utplsql="$(sys_value "$(printf '%s\n' 'begin dbms_output.put_line(ut3.ut_utils.gc_version); end;' '/')" || true)"
if [[ "${utplsql#v}" == "${UTPLSQL_VERSION#v}"* ]]; then
  pass "utPLSQL is at ${UTPLSQL_VERSION} (${utplsql})"
else
  fail "utPLSQL is at ${UTPLSQL_VERSION}" "ut3.ut_utils.gc_version: ${utplsql}"
fi

#########################################
log "Runner: sqlplus and SQLcl connect to the DB"

connected_sql="set heading off feedback off pagesize 0
select 'CONNECTED AS '||user from dual;
exit"

out="$(sqlplus_in "system/${DB_SYS_PWD}@${PDB_URL}" <<< "${connected_sql}" 2>&1 || true)"
if grep -q 'CONNECTED AS SYSTEM' <<< "${out}"; then pass "sqlplus in the runner connects to FREEPDB1"; else fail "sqlplus in the runner connects to FREEPDB1" "${out}"; fi

out="$(docker exec -i "${RUNNER}" sql -S -L "system/${DB_SYS_PWD}@${PDB_URL}" <<< "${connected_sql}" 2>&1 || true)"
if grep -q 'CONNECTED AS SYSTEM' <<< "${out}"; then pass "SQLcl (sql) in the runner connects to FREEPDB1"; else fail "SQLcl (sql) in the runner connects to FREEPDB1" "${out}"; fi

missing_tools="$(docker exec "${RUNNER}" bash -c 'for t in bash git curl jq zip sqlplus sql; do command -v "$t" > /dev/null || echo "$t"; done; (( BASH_VERSINFO[0] >= 4 )) || echo "bash>=4"')"
if [[ -z "${missing_tools}" ]]; then pass "runner has bash >= 4, git, curl, jq, zip, sqlplus and sql"; else fail "runner has every listed tool" "missing: ${missing_tools}"; fi

#########################################
log "ORDS serves APEX"

# The runner follows /ords/apex to the APEX sign-in page (/ords/ itself is
# the ORDS landing page). APEX redirects with a session cookie, hence the jar.
status=""
for _ in $(seq "$(( ${ORDS_TIMEOUT:-300} / 5 ))"); do
  status="$(docker exec "${RUNNER}" curl -sS -L -c /tmp/cookies -b /tmp/cookies -o /tmp/ords.html -w '%{http_code} %{url_effective}' http://ords:8080/ords/apex 2>&1 || true)"
  [[ "${status}" == 200* ]] && break
  if [[ "$(docker inspect -f '{{.State.Running}}' "${ORDS}")" != "true" ]]; then break; fi
  sleep 5
done
if [[ "${status}" == 200* ]] && docker exec "${RUNNER}" grep -q '<title>Oracle APEX - Sign In' /tmp/ords.html; then
  pass "ORDS serves the APEX sign-in page (${status#200 })"
else
  fail "ORDS serves the APEX sign-in page" "${status}"
fi

#########################################
log "Licences"

for image in db ords runner; do
  case "${image}" in
    db) container="${DB}" ref="${DB_IMAGE}" ;;
    ords) container="${ORDS}" ref="${ORDS_IMAGE}" ;;
    runner) container="${RUNNER}" ref="${RUNNER_IMAGE}" ;;
  esac
  licenses="$(docker exec "${container}" ls -A /licenses/ 2>&1 || true)"
  if [[ -n "${licenses}" && "${licenses}" != *"No such file"* ]]; then
    pass "${image}: /licenses/ is not empty ($(echo "${licenses}" | xargs))"
  else
    fail "${image}: /licenses/ is not empty" "${licenses}"
  fi
  label="$(docker image inspect -f '{{index .Config.Labels "org.opencontainers.image.licenses"}}' "${ref}")"
  if [[ -n "${label}" && "${label}" != "<no value>" ]]; then
    pass "${image}: org.opencontainers.image.licenses label (${label})"
  else
    fail "${image}: org.opencontainers.image.licenses label"
  fi
done

echo
echo "${passes} passed, ${failures} failed"
[[ ${failures} -eq 0 ]]
