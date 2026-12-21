#!/usr/bin/env bash
# Unit tests for the rest_compile client contract on dbFlow's side (issue #59,
# docs/adr/0005-api-level-minimum-and-submodule-install-script.md):
# - apply.sh (REST mode) asks GET compile once before its first REST request
#   and stops when the API level is below the minimum or the credentials
#   are rejected (401/403), in CI mode too
# - apply.sh warns, naming the refresh command, when the install script
#   copied to db/_setup/rest_compile/ has another c_version than the one in
#   the submodule
# - setup.sh -g copies only the install script of the project's mode, and
#   setup.sh --refresh-rest-setup rewrites the copy, also after a change of mode
# - REST_USES_OAUTH follows one rule in every REST code path (lib.sh
#   rest_uses_oauth, as the setup wizard): case ignored, only FALSE turns
#   OAuth off
# No database needed: apply.sh runs against a stub curl in a throwaway project.
#
#   bash tests/unit/rest_client_contract.test.sh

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

assert_ne() {
  local name=$1 unexpected=$2 actual=$3
  if [[ "${unexpected}" != "${actual}" ]]; then pass "${name}"; else fail "${name}" "did not expect '${unexpected}'"; fi
}

assert_contains() {
  local name=$1 needle=$2 haystack=$3
  if [[ "${haystack}" == *"${needle}"* ]]; then pass "${name}"; else fail "${name}" "'${needle}' not found in: ${haystack}"; fi
}

assert_not_contains() {
  local name=$1 needle=$2 haystack=$3
  if [[ "${haystack}" != *"${needle}"* ]]; then pass "${name}"; else fail "${name}" "'${needle}' unexpectedly found in: ${haystack}"; fi
}

assert_file() {
  local name=$1 file=$2
  if [[ -f "${file}" ]]; then pass "${name}"; else fail "${name}" "missing: ${file}"; fi
}

assert_no_file() {
  local name=$1 file=$2
  if [[ ! -e "${file}" ]]; then pass "${name}"; else fail "${name}" "unexpected: ${file}"; fi
}

assert_same() {
  local name=$1 expected_file=$2 actual_file=$3
  if cmp -s "${expected_file}" "${actual_file}"; then pass "${name}"; else fail "${name}" "${actual_file} differs from ${expected_file}"; fi
}

# the c_version of an install script, as a reader of the script sees it
c_version_of() {
  sed -n "s/^[[:space:]]*c_version[[:space:]]*constant[^']*'\([^']*\)'.*/\1/p" "$1" | head -n 1
}

SUBMODULE_VERSION="$(c_version_of "${DBFLOW_DIR}/scripts/setup/rest_compile/install.sql")"

#########################################
# rest_compile itself
#########################################

assert_eq "rest_compile.pks: c_version is the dbFlow release 4.0.0" "4.0.0" \
  "$(c_version_of "${DBFLOW_DIR}/scripts/setup/rest_compile/rest_compile.pks")"
assert_eq "rest_compile.pks: c_api_level is 4" "4" \
  "$(sed -n 's/^[[:space:]]*c_api_level[[:space:]]*constant[^=]*:=[[:space:]]*\([0-9]*\).*/\1/p' "${DBFLOW_DIR}/scripts/setup/rest_compile/rest_compile.pks")"
for script in install.sql install_no_oauth.sql; do
  assert_eq "${script} is generated from the current rest_compile.pks (c_version 4.0.0)" "4.0.0" \
    "$(c_version_of "${DBFLOW_DIR}/scripts/setup/rest_compile/${script}")"
done
assert_contains "test_endpoints.sh has the minimum api_level 4" 'MIN_API_LEVEL=4' \
  "$(cat "${DBFLOW_DIR}/scripts/setup/rest_compile/test_endpoints.sh")"
assert_contains "test_endpoints.sh checks api_level against the minimum" '"${info_api_level}" -ge ${MIN_API_LEVEL}' \
  "$(cat "${DBFLOW_DIR}/scripts/setup/rest_compile/test_endpoints.sh")"

#########################################
# apply.sh: API level and credentials
#########################################

STUB_BIN="${WORK}/bin"
mkdir -p "${STUB_BIN}"

# Stub curl for the rest_compile endpoints. Every call is logged as
# "<METHOD> <last path segment>" to STUB_LOG. GET /compile answers
# STUB_INFO_BODY with the HTTP status STUB_INFO_STATUS (default 200 and
# api_level 4). The OAuth token URL answers an access token. The status is printed only for a --write-out/-w with
# %{http_code}, the way curl does. Any POST answers success:true.
cat > "${STUB_BIN}/curl" <<'STUB'
#!/usr/bin/env bash
method=GET prev="" write_out=""
for a in "$@"; do
  [[ "${prev}" == "-X" ]] && method="${a}"
  [[ "${prev}" == "-w" || "${prev}" == "--write-out" ]] && write_out="${a}"
  prev="${a}"
done
url="${*: -1}"
echo "${method} ${url##*/}" >> "${STUB_LOG}"
if [[ -n "${STUB_CURL_RC:-}" ]]; then
  echo "curl: (${STUB_CURL_RC}) Could not resolve host: stub" >&2
  exit "${STUB_CURL_RC}"
fi
if [[ "${url}" == */oauth/token ]]; then
  printf '%s' '{"access_token":"tok","token_type":"bearer","expires_in":3600}'
  status=200
elif [[ "${method}" == GET ]]; then
  default_info='{"success":true,"version":"4.0.0","api_level":4}'
  printf '%s' "${STUB_INFO_BODY:-${default_info}}"
  status="${STUB_INFO_STATUS:-200}"
else
  printf '%s' '{"success":true,"log_results":[]}'
  status=200
fi
if [[ -n "${write_out}" ]]; then
  write_out="${write_out//%\{http_code\}/${status}}"
  printf "${write_out}"
fi
exit 0
STUB
chmod +x "${STUB_BIN}/curl"

# Creates a SINGLE REST project with folder db/app and an init artifact
# 1.0.0 in the depot whose install file calls tables/t1.sql.
# $2: REST_USES_OAUTH (default FALSE)
make_project() {
  local dir=$1 uses_oauth=${2:-FALSE}
  rm -rf "${dir}"
  mkdir -p "${dir}/_depot/develop" "${dir}/stage/db/app/tables"
  ln -s "${DBFLOW_DIR}" "${dir}/.dbFlow"
  cat > "${dir}/build.env" <<ENV
PROJECT=demo
PROJECT_MODE=SINGLE
APP_SCHEMA=app
ENV
  cat > "${dir}/apply.env" <<ENV
CONN_MODE=REST
REST_SQL_URL=http://stub/ords/app/dbflow/deploy
REST_USES_OAUTH=${uses_oauth}
REST_OAUTH_TOKEN_URL=http://stub/ords/app/oauth/token
# the stub speaks http:// (#134)
REST_ALLOW_HTTP=TRUE
REST_OAUTH_BASIC_B64=YWJjOmRlZg==
REST_CLIENT_TOKEN=secret
REST_APP_SCHEMA=APP_DEV
REST_WORKSPACE=DEMO
DEPOT_PATH=_depot
STAGE=develop
LOG_PATH=_logs
ENV
  grep -m1 -o 'WHENEVER SQLERROR EXIT [A-Z.]*' "${DBFLOW_DIR}/build.sh" > "${dir}/stage/db/app/init_app_1.0.0.sql"
  echo "create table t1 (id number);" > "${dir}/stage/db/app/tables/t1.sql"
  echo "@@tables/t1.sql" >> "${dir}/stage/db/app/init_app_1.0.0.sql"
  (cd "${dir}/stage" && tar -czf "${dir}/_depot/develop/init_1.0.0.tar.gz" .)
  rm -rf "${dir}/stage"
}

# Runs apply.sh --init 1.0.0 in CI mode in project $1; sets $out and $rc.
run_apply() {
  local dir=$1
  : > "${WORK}/stub.log"
  out="$(cd "${dir}" && PATH="${STUB_BIN}:${PATH}" STUB_LOG="${WORK}/stub.log" DBFLOW_JENKINS=1 \
    ./.dbFlow/apply.sh --init --version 1.0.0 2>&1 < /dev/null)"
  rc=$?
}

project="${WORK}/level4"
make_project "${project}"
run_apply "${project}"
assert_eq "a level 4 server: the deployment runs (exit 0)" "0" "${rc}"
assert_contains "a level 4 server: the files are sent" "POST compile" "$(cat "${WORK}/stub.log")"
assert_eq "a level 4 server: GET compile is asked once" "1" "$(grep -c '^GET compile' "${WORK}/stub.log")"
assert_eq "a level 4 server: GET compile comes before the first POST" "GET compile" "$(head -n 1 "${WORK}/stub.log")"

project="${WORK}/level5"
make_project "${project}"
STUB_INFO_BODY='{"success":true,"version":"5.0.0","api_level":5}' run_apply "${project}"
assert_eq "a higher level (5) is accepted" "0" "${rc}"

for level_body in '{"success":true,"version":"1.3.1","api_level":3}' '{"success":true}'; do
  project="${WORK}/level_low"
  make_project "${project}"
  STUB_INFO_BODY="${level_body}" run_apply "${project}"
  assert_ne "a server answering ${level_body}: apply.sh exits non-zero" "0" "${rc}"
  assert_not_contains "a server answering ${level_body}: nothing is deployed" "POST" "$(cat "${WORK}/stub.log")"
  assert_contains "a server answering ${level_body}: an upgrade hint names the minimum level" "api_level 4" "${out}"
  assert_contains "a server answering ${level_body}: the upgrade hint names the install script" \
    "db/_setup/rest_compile/install_no_oauth.sql" "${out}"
done

for status in 401 403; do
  project="${WORK}/creds_${status}"
  make_project "${project}"
  STUB_INFO_STATUS=${status} STUB_INFO_BODY='{"success":false,"error":"Unauthorized","message":"Invalid or missing x-dbflow-token header"}' \
    run_apply "${project}"
  assert_ne "HTTP ${status} from GET compile: apply.sh exits non-zero" "0" "${rc}"
  assert_not_contains "HTTP ${status} from GET compile: nothing is deployed" "POST" "$(cat "${WORK}/stub.log")"
  assert_contains "HTTP ${status} from GET compile: a credentials hint names REST_CLIENT_TOKEN" "REST_CLIENT_TOKEN" "${out}"
  assert_not_contains "HTTP ${status} from GET compile: no upgrade hint" "api_level 4" "${out}"
done

project="${WORK}/unreachable"
make_project "${project}"
STUB_CURL_RC=6 run_apply "${project}"
assert_eq "an unreachable server: apply.sh exits 2" "2" "${rc}"
assert_contains "an unreachable server: names the curl exit code" "curl exit code 6" "${out}"
assert_not_contains "an unreachable server: nothing is deployed" "POST" "$(cat "${WORK}/stub.log")"

project="${WORK}/oauth_403"
make_project "${project}" TRUE
STUB_INFO_STATUS=403 STUB_INFO_BODY='<html>403 Forbidden</html>' run_apply "${project}"
assert_ne "OAuth mode, HTTP 403 from GET compile: apply.sh exits non-zero" "0" "${rc}"
assert_contains "OAuth mode, HTTP 403 from GET compile: a credentials hint names REST_OAUTH_BASIC_B64" "REST_OAUTH_BASIC_B64" "${out}"

# REST_USES_OAUTH ignores case, like the setup wizard: only FALSE turns
# OAuth off, anything else (or nothing) keeps it on, in every REST code path
project="${WORK}/oauth_lowercase"
make_project "${project}" true
STUB_INFO_STATUS=401 STUB_INFO_BODY='{"success":false}' run_apply "${project}"
assert_contains "REST_USES_OAUTH=true: apply.sh asks the OAuth token URL" "token" "$(cat "${WORK}/stub.log")"
assert_contains "REST_USES_OAUTH=true: the credentials hint is the OAuth one" "REST_OAUTH_BASIC_B64" "${out}"

project="${WORK}/no_oauth_lowercase"
make_project "${project}" false
STUB_INFO_STATUS=401 STUB_INFO_BODY='{"success":false}' run_apply "${project}"
assert_not_contains "REST_USES_OAUTH=false: apply.sh does not ask the OAuth token URL" "token" "$(cat "${WORK}/stub.log")"
assert_contains "REST_USES_OAUTH=false: the credentials hint names install_no_oauth.sql" "install_no_oauth.sql" "${out}"

project="${WORK}/oauth_lowercase_copy"
make_project "${project}" true
mkdir -p "${project}/db/_setup/rest_compile"
cp "${DBFLOW_DIR}/scripts/setup/rest_compile/install.sql" "${project}/db/_setup/rest_compile/"
run_apply "${project}"
assert_eq "REST_USES_OAUTH=true with an install.sql copy: the deployment runs (exit 0)" "0" "${rc}"
assert_contains "REST_USES_OAUTH=true with an install.sql copy: the OAuth token is asked" "token" "$(cat "${WORK}/stub.log")"
assert_not_contains "REST_USES_OAUTH=true with an install.sql copy: no other-mode warning" "--refresh-rest-setup" "${out}"

#########################################
# apply.sh: stale copy of the install script
#########################################

project="${WORK}/copy_current"
make_project "${project}"
mkdir -p "${project}/db/_setup/rest_compile"
cp "${DBFLOW_DIR}/scripts/setup/rest_compile/install_no_oauth.sql" "${project}/db/_setup/rest_compile/"
run_apply "${project}"
assert_eq "a current copy: the deployment runs (exit 0)" "0" "${rc}"
assert_not_contains "a current copy: no warning" "--refresh-rest-setup" "${out}"

project="${WORK}/copy_stale"
make_project "${project}"
mkdir -p "${project}/db/_setup/rest_compile"
sed "s/c_version   constant varchar2(20) := '[^']*'/c_version   constant varchar2(20) := '1.3.1'/" \
  "${DBFLOW_DIR}/scripts/setup/rest_compile/install_no_oauth.sql" > "${project}/db/_setup/rest_compile/install_no_oauth.sql"
cp "${project}/db/_setup/rest_compile/install_no_oauth.sql" "${WORK}/stale_before.sql"
run_apply "${project}"
assert_eq "a stale copy: the deployment still runs (exit 0)" "0" "${rc}"
assert_contains "a stale copy: the warning names the refresh command" ".dbFlow/setup.sh --refresh-rest-setup" "${out}"
assert_contains "a stale copy: the warning names both versions" "1.3.1" "${out}"
assert_contains "a stale copy: the warning names the submodule's version" "${SUBMODULE_VERSION}" "${out}"
assert_same "a stale copy: apply.sh never rewrites the copy" \
  "${WORK}/stale_before.sql" "${project}/db/_setup/rest_compile/install_no_oauth.sql"

project="${WORK}/copy_other_mode"
make_project "${project}" FALSE
mkdir -p "${project}/db/_setup/rest_compile"
cp "${DBFLOW_DIR}/scripts/setup/rest_compile/install.sql" "${project}/db/_setup/rest_compile/"
run_apply "${project}"
assert_eq "a copy of the other mode's script: the deployment still runs (exit 0)" "0" "${rc}"
assert_contains "a copy of the other mode's script: the warning names the refresh command" ".dbFlow/setup.sh --refresh-rest-setup" "${out}"

#########################################
# setup.sh: copy and refresh
#########################################

REQUIRED_REST=( wiz_build_branch=develop wiz_create_changelogs=N wiz_depot_path=_depot
                wiz_stage=develop wiz_sqlcli=sqlplus wiz_logpath=_log wiz_clear_schema_on_init=NO
                wiz_project_mode=S wiz_conn_mode=REST wiz_rest_sql_url=https://example.com/ords/ws/dbflow/deploy
                wiz_rest_app_schema=foo wiz_rest_workspace=ws
                wiz_rest_oauth_token_url=https://example.com/ords/oauth/token wiz_rest_oauth_basic_b64=abc )

# run_setup <project> <var=value>... -- <setup args>... ; sets $out and $rc
run_setup() {
  local project=$1 vars=()
  shift
  while [[ $# -gt 0 && $1 != "--" ]]; do vars+=( "$1" ); shift; done
  shift
  out="$(cd "${project}" && env -i PATH="${PATH}" HOME="${HOME}" TERM=dumb "${vars[@]}" \
           bash .dbFlow/setup.sh "$@" 2>&1 </dev/null)"
  rc=$?
}

new_project() {
  local project
  project="$(mktemp -d "${WORK}/project.XXXXXX")"
  ln -s "${DBFLOW_DIR}" "${project}/.dbFlow"
  echo "${project}"
}

copy_dir() { echo "$1/db/_setup/rest_compile"; }

project="$(new_project)"
run_setup "${project}" "${REQUIRED_REST[@]}" wiz_rest_uses_oauth=TRUE -- -g foo -w
assert_eq "setup.sh -g, OAuth: exits 0" "0" "${rc}"
assert_file "setup.sh -g, OAuth: copies install.sql" "$(copy_dir "${project}")/install.sql"
assert_file "setup.sh -g, OAuth: copies readme.md" "$(copy_dir "${project}")/readme.md"
assert_no_file "setup.sh -g, OAuth: does not copy install_no_oauth.sql" "$(copy_dir "${project}")/install_no_oauth.sql"
assert_contains "setup.sh -g, OAuth: the hint names install.sql" "db/_setup/rest_compile/install.sql" "${out}"

project="$(new_project)"
run_setup "${project}" "${REQUIRED_REST[@]}" wiz_rest_uses_oauth=FALSE -- -g foo -w
assert_eq "setup.sh -g, token only: exits 0" "0" "${rc}"
assert_file "setup.sh -g, token only: copies install_no_oauth.sql" "$(copy_dir "${project}")/install_no_oauth.sql"
assert_file "setup.sh -g, token only: copies readme.md" "$(copy_dir "${project}")/readme.md"
assert_no_file "setup.sh -g, token only: does not copy install.sql" "$(copy_dir "${project}")/install.sql"
assert_contains "setup.sh -g, token only: the hint names install_no_oauth.sql" "db/_setup/rest_compile/install_no_oauth.sql" "${out}"
assert_not_contains "setup.sh -g, token only: the hint does not name install.sql" "rest_compile/install.sql" "${out}"

# refresh: the stale copy of a token-only project is rewritten
echo "stale" > "$(copy_dir "${project}")/install_no_oauth.sql"
echo "stale" > "$(copy_dir "${project}")/readme.md"
run_setup "${project}" -- --refresh-rest-setup
assert_eq "--refresh-rest-setup exits 0" "0" "${rc}"
assert_same "--refresh-rest-setup rewrites the install script from the submodule" \
  "${DBFLOW_DIR}/scripts/setup/rest_compile/install_no_oauth.sql" "$(copy_dir "${project}")/install_no_oauth.sql"
assert_same "--refresh-rest-setup rewrites the readme from the submodule" \
  "${DBFLOW_DIR}/scripts/setup/rest_compile/readme.md" "$(copy_dir "${project}")/readme.md"
assert_no_file "--refresh-rest-setup, token only: no install.sql" "$(copy_dir "${project}")/install.sql"

# refresh after a change of mode: the other mode's script goes away
sed -i.bak 's/^REST_USES_OAUTH=.*/REST_USES_OAUTH=TRUE/' "${project}/apply.env" && rm -f "${project}/apply.env.bak"
run_setup "${project}" -- --refresh-rest-setup
assert_eq "--refresh-rest-setup after a change to OAuth exits 0" "0" "${rc}"
assert_file "--refresh-rest-setup after a change to OAuth: copies install.sql" "$(copy_dir "${project}")/install.sql"
assert_no_file "--refresh-rest-setup after a change to OAuth: removes install_no_oauth.sql" "$(copy_dir "${project}")/install_no_oauth.sql"

# the environment wins over apply.env (ADR 0002)
run_setup "${project}" REST_USES_OAUTH=FALSE -- --refresh-rest-setup
assert_file "--refresh-rest-setup with REST_USES_OAUTH=FALSE from the environment: copies install_no_oauth.sql" "$(copy_dir "${project}")/install_no_oauth.sql"
assert_no_file "--refresh-rest-setup with REST_USES_OAUTH=FALSE from the environment: removes install.sql" "$(copy_dir "${project}")/install.sql"

project="$(new_project)"
run_setup "${project}" -- --refresh-rest-setup
assert_ne "--refresh-rest-setup outside a dbFlow project exits non-zero" "0" "${rc}"
assert_no_file "--refresh-rest-setup outside a dbFlow project writes nothing" "$(copy_dir "${project}")"

echo
echo "${passes} passed, ${failures} failed"
[[ ${failures} -eq 0 ]]
