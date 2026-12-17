#!/usr/bin/env bash
# Unit tests for schema detection after load_project_env (issue #107): the
# schemas of a project come from its settings, so they are known only once
# build.env is loaded. In FLEX they are the folders below db/.
# No database needed.
#
#   bash tests/unit/flex_schemas.test.sh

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
  if [[ "${haystack}" == *"${needle}"* ]]; then pass "${name}"; else fail "${name}" "'${needle}' not found in: ${haystack}"; fi
}

# Creates a project dir with build.env content $1 and the folders below db/
# given as $2.., prints its path.
make_project() {
  local project folder
  project="$(mktemp -d "${WORK}/project.XXXXXX")"
  printf '%s\n' "$1" > "${project}/build.env"
  shift
  for folder in "$@"; do
    mkdir -p "${project}/db/${folder}"
  done
  echo "${project}"
}

# Runs a snippet in a fresh bash in project $1 that has sourced lib.sh and
# loaded the project settings, as build.sh and apply.sh do.
in_project() {
  (cd "$1" && env -u PROJECT_MODE -u APP_SCHEMA -u DATA_SCHEMA -u LOGIC_SCHEMA \
    bash -c "source '${DBFLOW_DIR}/lib.sh'; set +o errexit; load_project_env; $2" 2>&1)
}

#########################################
# load_project_env
#########################################

project="$(make_project 'PROJECT_MODE=FLEX' 02_shop_app shop_data _setup .hooks)"
out="$(in_project "${project}" 'echo "folders=[${DBFOLDERS[*]}] schemas=[${SCHEMAS[*]}]"')"
assert_eq "FLEX: the folders below db/ are the schemas, without _setup and .hooks" \
  "folders=[02_shop_app shop_data] schemas=[shop_app shop_data]" "${out}"

project="$(make_project $'PROJECT_MODE=SINGLE\nAPP_SCHEMA=demo_app' demo)"
out="$(in_project "${project}" 'echo "folders=[${DBFOLDERS[*]}] schemas=[${SCHEMAS[*]}]"')"
assert_eq "SINGLE: the schema is APP_SCHEMA from build.env" \
  "folders=[demo_app] schemas=[demo_app]" "${out}"

project="$(make_project $'PROJECT_MODE=MULTI\nDATA_SCHEMA=d_data\nLOGIC_SCHEMA=d_logic\nAPP_SCHEMA=d_app' d_data d_logic d_app)"
out="$(in_project "${project}" 'echo "schemas=[${SCHEMAS[*]}]"')"
assert_eq "MULTI: the schemas are DATA_SCHEMA, LOGIC_SCHEMA and APP_SCHEMA from build.env" \
  "schemas=[d_data d_logic d_app]" "${out}"

#########################################
# apply.sh --init without a schema install file
#########################################

# Stub sqlplus: answers the connection check and the proxy preflight, logs
# every script it runs to STUB_LOG.
STUB_BIN="${WORK}/bin"
mkdir -p "${STUB_BIN}"
cat > "${STUB_BIN}/sqlplus" <<'STUB'
#!/usr/bin/env bash
script=""
for a in "$@"; do
  if [[ "${a}" == @* && -z "${script}" ]]; then script="${a#@}"; fi
done
if [[ -z "${script}" ]]; then
  text="$(cat)"
  if [[ "${text}" == *"connected to schema"* ]]; then echo "connected to schema STUB"; exit 0; fi
  if [[ "${text}" == *user_proxies* ]]; then echo "DBFLOW_PROXY_COUNT:0"; exit 0; fi
  echo "RUN <block>" >> "${STUB_LOG}"
else
  echo "RUN ${script}" >> "${STUB_LOG}"
fi
exit 0
STUB
chmod +x "${STUB_BIN}/sqlplus"

# Creates a FLEX project in $1 with an init artifact 1.0.0 in the depot and
# CLEAR_SCHEMA_ON_INIT=YES, so a step that changes the target shows up in the
# stub log as drop_all.sql. The artifact by $2:
#   INSTALL   db/shop_app with its install file init_shop_app_1.0.0.sql
#   NOINSTALL db/shop_app with only a table file
#   NODB      no db folder (an APEX/REST-only init); the project itself has
#             db/shop_app checked out, as a repo that applies in place does
make_flex_apply_project() {
  local dir=$1 kind=$2
  rm -rf "${dir}"
  mkdir -p "${dir}/_depot/develop" "${dir}/stage"
  ln -s "${DBFLOW_DIR}" "${dir}/.dbFlow"
  printf '%s\n' "PROJECT=shop" "PROJECT_MODE=FLEX" > "${dir}/build.env"
  cat > "${dir}/apply.env" <<ENV
DB_APP_USER=SHOP_DEPL
DB_APP_PWD="!$(echo secret | base64)"
DB_TNS=db:1521/pdb
CONN_MODE=SQLNET
DEPOT_PATH=_depot
STAGE=develop
LOG_PATH=_logs
CLEAR_SCHEMA_ON_INIT=YES
ENV
  if [[ ${kind} == "NODB" ]]; then
    mkdir -p "${dir}/db/shop_app/tables" "${dir}/stage/reports"
    echo "create table t1 (id number);" > "${dir}/db/shop_app/tables/t1.sql"
    echo "report" > "${dir}/stage/reports/r1.txt"
  else
    mkdir -p "${dir}/stage/db/shop_app/tables"
    echo "create table t1 (id number);" > "${dir}/stage/db/shop_app/tables/t1.sql"
  fi
  if [[ ${kind} == "INSTALL" ]]; then
    echo "@@tables/t1.sql" > "${dir}/stage/db/shop_app/init_shop_app_1.0.0.sql"
  fi
  (cd "${dir}/stage" && tar -czf "${dir}/_depot/develop/init_1.0.0.tar.gz" .)
  rm -rf "${dir}/stage"
}

# Runs apply.sh --init 1.0.0 in project $1; prints "<exit code>|<output>".
run_apply() {
  local out rc
  : > "${WORK}/stub.log"
  out="$(cd "$1" && PATH="${STUB_BIN}:${PATH}" STUB_LOG="${WORK}/stub.log" DBFLOW_JENKINS=1 \
    ./.dbFlow/apply.sh --init --version 1.0.0 2>&1 < /dev/null)"
  rc=$?
  echo "${rc}|${out}"
}

project="${WORK}/apply_without_install"
make_flex_apply_project "${project}" NOINSTALL
result="$(run_apply "${project}")"
assert_eq "apply.sh --init with db/shop_app but no install file exits 1" "1" "${result%%|*}"
assert_contains "apply.sh --init with db/shop_app but no install file names the missing file" \
  "db/shop_app/init_shop_app_1.0.0.sql" "${result}"
assert_contains "apply.sh --init with db/shop_app but no install file records the deployment as failure" \
  "failure" "$(cat "${project}/version.md" 2>/dev/null)"
assert_eq "apply.sh --init with db/shop_app but no install file fails before it changes the target" \
  "" "$(cat "${WORK}/stub.log")"

project="${WORK}/apply_without_db"
make_flex_apply_project "${project}" NODB
result="$(run_apply "${project}")"
assert_eq "apply.sh --init of an artifact without db folder exits 0" "0" "${result%%|*}"

project="${WORK}/apply_with_install"
make_flex_apply_project "${project}" INSTALL
result="$(run_apply "${project}")"
assert_eq "apply.sh --init with the schema install file exits 0" "0" "${result%%|*}"
assert_contains "apply.sh --init with the schema install file runs it" "init_shop_app_1.0.0.sql" "$(cat "${WORK}/stub.log")"

echo
echo "${passes} passed, ${failures} failed"
[[ ${failures} -eq 0 ]]
