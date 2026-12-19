#!/usr/bin/env bash
# Unit tests for the fixture renderer of the Docker test harness (#65),
# tests/lib/fixture.sh: the schema folders and schemas a test case's project
# mode gives the data, logic and app parts, and that rendering a fixture
# version gives each mode's layout. Renders the small sample fixture in
# tests/unit/harness_fixture/ (not the real one in tests/fixtures/).
# No database and no Docker needed.
#
#   bash tests/unit/harness_fixture.test.sh

DBFLOW_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/harness_fixture.XXXXXX")"
trap 'rm -rf "${WORK}"' EXIT

# shellcheck source=../lib/fixture.sh
source "${DBFLOW_DIR}/tests/lib/fixture.sh"

failures=0
passes=0

pass() { passes=$((passes + 1)); echo "ok   - $1"; }
fail() { failures=$((failures + 1)); echo "FAIL - $1"; if [[ -n "${2:-}" ]]; then echo "       $2"; fi; }

assert_eq() {
  local name=$1 expected=$2 actual=$3
  if [[ "${expected}" == "${actual}" ]]; then pass "${name}"; else fail "${name}" "expected '${expected}', got '${actual}'"; fi
}

# case_file <mode> : a case file like tests/cases/*.env for project p_<mode>
case_file() {
  local mode=$1 lower
  lower="$(echo "$1" | tr '[:upper:]' '[:lower:]')"
  local file="${WORK}/${lower}.env"
  cat > "${file}" <<EOF
# sample case
PROJECT=p_${lower}
PROJECT_MODE=${mode}
CONN_MODE=SQLNET
SQLCLI=sqlplus
DB_APP_USER=p_${lower}_depl
WORKSPACE=ws_${lower}
APP_ID=7100
SMOKE=NO
EOF
  echo "${file}"
}

SINGLE_CASE="$(case_file SINGLE)"
MULTI_CASE="$(case_file MULTI)"
FLEX_CASE="$(case_file FLEX)"

#########################################
# fixture_folders / fixture_schemas <case-file>
#########################################

assert_eq "SINGLE: every part is in the one folder <PROJECT>" "p_single p_single p_single" "$(fixture_folders "${SINGLE_CASE}")"
assert_eq "SINGLE: every part is in DB_APP_USER (ADR 0007)" "p_single_depl p_single_depl p_single_depl" "$(fixture_schemas "${SINGLE_CASE}")"
assert_eq "MULTI: <PROJECT>_data, _logic, _app folders" "p_multi_data p_multi_logic p_multi_app" "$(fixture_folders "${MULTI_CASE}")"
assert_eq "MULTI: the schemas are the folders" "p_multi_data p_multi_logic p_multi_app" "$(fixture_schemas "${MULTI_CASE}")"
assert_eq "FLEX: data and logic in 01_<PROJECT>_data, app in 02_<PROJECT>_app" \
  "01_p_flex_data 01_p_flex_data 02_p_flex_app" "$(fixture_folders "${FLEX_CASE}")"
assert_eq "FLEX: the schemas are the folders without their prefix" "p_flex_data p_flex_data p_flex_app" "$(fixture_schemas "${FLEX_CASE}")"

sed 's/^PROJECT_MODE=.*/PROJECT_MODE=OTHER/' "${SINGLE_CASE}" > "${WORK}/other.env"
fixture_folders "${WORK}/other.env" > /dev/null 2>&1
assert_eq "an unknown PROJECT_MODE is an error" "1" "$?"
fixture_schemas "${WORK}/other.env" > /dev/null 2>&1
assert_eq "an unknown PROJECT_MODE is an error for the schemas too" "1" "$?"
out="$(fixture_render v1 "${WORK}/other.env" "${WORK}" 2>&1)"
assert_eq "rendering for an unknown PROJECT_MODE is an error" "1" "$?"

#########################################
# fixture_render <version> <case-file> <project-dir>
#########################################

FIXTURES_DIR="${DBFLOW_DIR}/tests/unit/harness_fixture"

# project <mode> : a generated project of the sample case, with what the
# renderer must leave alone and the empty folders dbFlow generates
project() {
  local lower dir
  lower="$(echo "$1" | tr '[:upper:]' '[:lower:]')"
  dir="${WORK}/${lower}-$2"
  mkdir -p "${dir}/.dbFlow" "${dir}/db/_setup/users" "${dir}/static/f7100" "${dir}/_depot/develop" \
           "${dir}/db/p_${lower}/tables" "${dir}/apex" "${dir}/rest"
  echo "dbflow" > "${dir}/.dbFlow/setup.sh"
  echo "user" > "${dir}/db/_setup/users/01_create.sql"
  echo "APP=1" > "${dir}/apply.env"
  echo "BUILD=1" > "${dir}/build.env"
  echo "static" > "${dir}/static/f7100/app.js"
  echo "depot" > "${dir}/_depot/develop/init_1.0.0.tar.gz"
  echo "${dir}"
}

# content <dir> : the project's files the fixture owns, sorted
content() {
  (cd "$1" && find db apex rest -type f ! -path 'db/_setup/*' | LC_ALL=C sort | tr '\n' ' ')
}

# untouched <name> <dir> : what the renderer must never touch is still there
untouched() {
  local dir=$2 got
  got="$(cat "${dir}/.dbFlow/setup.sh" "${dir}/db/_setup/users/01_create.sql" "${dir}/apply.env" "${dir}/build.env" \
             "${dir}/static/f7100/app.js" "${dir}/_depot/develop/init_1.0.0.tar.gz" 2>&1 | tr '\n' ' ')"
  assert_eq "$1: .dbFlow, db/_setup, apply.env, build.env, static and the depot untouched" \
    "dbflow user APP=1 BUILD=1 static depot " "${got}"
}

render_all_modes() {
  local label=$1 dir

  dir="$(project SINGLE "${label}")"
  fixture_render v1 "${SINGLE_CASE}" "${dir}"
  assert_eq "${label} SINGLE v1: render exits 0" "0" "$?"
  assert_eq "${label} SINGLE v1: every part in db/<PROJECT>, apex/f<APP_ID>, rest/modules" \
    "apex/f7100/application/pages/page_00001.sql db/p_single/dml/base/grants.sql db/p_single/tables/t_s.sql db/p_single/views/v_app.sql db/p_single/views/v_s.sql rest/modules/items/items.module.sql " \
    "$(content "${dir}")"
  untouched "${label} SINGLE v1" "${dir}"
  fixture_render v2 "${SINGLE_CASE}" "${dir}"
  assert_eq "${label} SINGLE v2: a file missing from v2 is deleted, a new one added" \
    "apex/f7100/application/pages/page_00001.sql db/p_single/dml/base/grants.sql db/p_single/tables/t_s.sql db/p_single/tables/t_s2.sql db/p_single/views/v_s.sql rest/modules/items/items.module.sql " \
    "$(content "${dir}")"
  untouched "${label} SINGLE v2" "${dir}"
  assert_eq "${label} SINGLE v2: checks.sql and patch_log.expect stay out of the project" \
    "" "$(find "${dir}" -name checks.sql -o -name patch_log.expect)"
  SINGLE_DIR=${dir}

  dir="$(project MULTI "${label}")"
  fixture_render v1 "${MULTI_CASE}" "${dir}"
  assert_eq "${label} MULTI v1: render exits 0" "0" "$?"
  assert_eq "${label} MULTI v1: db/<PROJECT>_data, _logic, _app, apex/f<APP_ID>, rest/modules" \
    "apex/f7100/application/pages/page_00001.sql db/p_multi_app/views/v_app.sql db/p_multi_data/dml/base/grants.sql db/p_multi_data/tables/t_s.sql db/p_multi_logic/views/v_s.sql rest/modules/items/items.module.sql " \
    "$(content "${dir}")"
  fixture_render v2 "${MULTI_CASE}" "${dir}"
  assert_eq "${label} MULTI v2: snapshot" \
    "apex/f7100/application/pages/page_00001.sql db/p_multi_data/dml/base/grants.sql db/p_multi_data/tables/t_s.sql db/p_multi_data/tables/t_s2.sql db/p_multi_logic/views/v_s.sql rest/modules/items/items.module.sql " \
    "$(content "${dir}")"
  untouched "${label} MULTI v2" "${dir}"
  MULTI_DIR=${dir}

  # FLEX: setup.sh -g generated db/p_flex_app, which the fixture does not use
  dir="$(project FLEX "${label}")"
  mkdir -p "${dir}/db/p_flex_app/tables"
  fixture_render v1 "${FLEX_CASE}" "${dir}"
  assert_eq "${label} FLEX v1: render exits 0" "0" "$?"
  assert_eq "${label} FLEX v1: db/01_<PROJECT>_data (data, logic), 02_<PROJECT>_app, apex/<app>/<ws>/f<APP_ID>, rest/<app>" \
    "apex/p_flex_app/ws_flex/f7100/application/pages/page_00001.sql db/01_p_flex_data/dml/base/grants.sql db/01_p_flex_data/tables/t_s.sql db/01_p_flex_data/views/v_s.sql db/02_p_flex_app/views/v_app.sql rest/p_flex_app/modules/items/items.module.sql " \
    "$(content "${dir}")"
  assert_eq "${label} FLEX v1: the generated folders the fixture does not use are gone" \
    "01_p_flex_data 02_p_flex_app _setup" "$(LC_ALL=C ls "${dir}/db" | LC_ALL=C sort | tr '\n' ' ' | sed 's/ $//')"
  fixture_render v2 "${FLEX_CASE}" "${dir}"
  assert_eq "${label} FLEX v2: snapshot" \
    "apex/p_flex_app/ws_flex/f7100/application/pages/page_00001.sql db/01_p_flex_data/dml/base/grants.sql db/01_p_flex_data/tables/t_s.sql db/01_p_flex_data/tables/t_s2.sql db/01_p_flex_data/views/v_s.sql rest/p_flex_app/modules/items/items.module.sql " \
    "$(content "${dir}")"
  untouched "${label} FLEX v2" "${dir}"
  FLEX_DIR=${dir}
}

if command -v rsync > /dev/null 2>&1; then
  render_all_modes rsync
else
  echo "skip - rsync not installed"
fi
FIXTURE_NO_RSYNC=YES render_all_modes copy

#########################################
# content: tokens and grants between parts that share a schema
#########################################

# lines <file> : the file's lines, joined with " | "
lines() { awk 'NR > 1 { printf " | " } { printf "%s", $0 }' "$1"; }

assert_eq "MULTI: content tokens are the schemas, workspace and APP_ID in uppercase" \
  "p_default_owner=>'P_MULTI_APP' | p_workspace=>'WS_MULTI' | p_id=>7100" \
  "$(lines "${MULTI_DIR}/apex/f7100/application/pages/page_00001.sql")"
assert_eq "MULTI: a reference to another part names its schema" \
  "create or replace view v_s as select * from P_MULTI_DATA.t_s;" "$(lines "${MULTI_DIR}/db/p_multi_logic/views/v_s.sql")"
assert_eq "SINGLE: content tokens name DB_APP_USER, not the folder" \
  "p_default_owner=>'P_SINGLE_DEPL' | p_workspace=>'WS_SINGLE' | p_id=>7100" \
  "$(lines "${SINGLE_DIR}/apex/f7100/application/pages/page_00001.sql")"
assert_eq "FLEX: logic refers to data in the same schema" \
  "create or replace view v_s as select * from P_FLEX_DATA.t_s;" "$(lines "${FLEX_DIR}/db/01_p_flex_data/views/v_s.sql")"

assert_eq "MULTI: every grant between parts is kept" \
  "-- the sample grants of the data part | grant select on P_MULTI_DATA.t_s to P_MULTI_LOGIC; |   GRANT select, insert ON P_MULTI_DATA.t_s TO P_MULTI_APP with grant option; | grant select on t_s to public;" \
  "$(lines "${MULTI_DIR}/db/p_multi_data/dml/base/grants.sql")"
assert_eq "FLEX: the grant from data to logic (one schema) is left out, data to app kept" \
  "-- the sample grants of the data part | -- fixture: grant left out, data and logic share the schema P_FLEX_DATA: grant select on P_FLEX_DATA.t_s to P_FLEX_DATA; |   GRANT select, insert ON P_FLEX_DATA.t_s TO P_FLEX_APP with grant option; | grant select on t_s to public;" \
  "$(lines "${FLEX_DIR}/db/01_p_flex_data/dml/base/grants.sql")"
assert_eq "SINGLE: every grant between parts is left out, others kept" \
  "0 2 1" \
  "$(f="${SINGLE_DIR}/db/p_single/dml/base/grants.sql"
     echo "$(grep -ci '^ *grant .* to P_SINGLE_DEPL' "${f}") $(grep -c '^-- fixture: grant left out' "${f}") $(grep -c '^grant select on t_s to public;$' "${f}")")"

#########################################
# errors
#########################################

bad_fixture() {
  local name=$1
  rm -rf "${WORK}/bad"
  mkdir -p "${WORK}/bad/${name}"
  cp -R "${FIXTURES_DIR}/v1/." "${WORK}/bad/${name}/"
  echo "${WORK}/bad/${name}"
}

dir="$(project MULTI errors)"
out="$(fixture_render v9 "${MULTI_CASE}" "${dir}" 2>&1)"
assert_eq "an unknown version is an error" "1" "$?"

src="$(bad_fixture extra)"
mkdir -p "${src}/static" && echo x > "${src}/static/x.js"
out="$(FIXTURES_DIR="${WORK}/bad" fixture_render extra "${MULTI_CASE}" "${dir}" 2>&1)"
assert_eq "a top folder other than db, apex, rest is an error" "1" "$?"
[[ "${out}" == *"static"* ]] && pass "the error names it" || fail "the error names it" "${out}"

src="$(bad_fixture setup)"
mkdir -p "${src}/db/_setup" && echo x > "${src}/db/_setup/x.sql"
FIXTURES_DIR="${WORK}/bad" fixture_render setup "${MULTI_CASE}" "${dir}" > /dev/null 2>&1
assert_eq "a fixture with db/_setup is an error" "1" "$?"

# FLEX puts data and logic into one folder: the same file in both collides
src="$(bad_fixture clash)"
mkdir -p "${src}/db/__DATA__/views" && cp "${src}/db/__LOGIC__/views/v_s.sql" "${src}/db/__DATA__/views/"
FIXTURES_DIR="${WORK}/bad" fixture_render clash "${MULTI_CASE}" "${dir}" > /dev/null 2>&1
assert_eq "MULTI: the same file in data and logic is fine" "0" "$?"
dir="$(project FLEX errors)"
out="$(FIXTURES_DIR="${WORK}/bad" fixture_render clash "${FLEX_CASE}" "${dir}" 2>&1)"
assert_eq "FLEX: the same file in data and logic is an error" "1" "$?"
[[ "${out}" == *"db/01_p_flex_data/views/v_s.sql"* ]] && pass "the error names the file" || fail "the error names the file" "${out}"
assert_eq "a failed render leaves the project alone" "" "$(content "${dir}")"

assert_eq "fixture_checks names the version's checks.sql" "${FIXTURES_DIR}/v2/checks.sql" "$(fixture_checks v2)"
assert_eq "fixture_patch_log_expect names the version's patch_log.expect" \
  "${FIXTURES_DIR}/v2/patch_log.expect" "$(fixture_patch_log_expect v2)"

#########################################
echo
echo "${passes} passed, ${failures} failed"
[[ ${failures} -eq 0 ]]
