#!/usr/bin/env bash
# Unit tests for gentest.sh (#66): the path coverage the harness writes into
# each fixture snapshot. For SINGLE, MULTI and FLEX it generates a project,
# renders the fixture (v1, then v2), runs gentest.sh --init --hooks (v1) and
# --patch --hooks (v2), and builds with build.sh as the harness does. The
# files build.sh calls must be exactly the ones the post hook of each schema
# expects, in the same order, and so must the paths they insert into
# DBFLOW_TEST; that is what the hook compares in the DB. A removed and two
# swapped generated files must make them differ.
# No database and no Docker needed.
#
#   bash tests/unit/gentest.test.sh
#   KEEP_WORK=1 bash tests/unit/gentest.test.sh   # keeps and prints the work folder

DBFLOW_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/gentest.XXXXXX")"
[[ -n ${KEEP_WORK:-} ]] && echo "WORK=${WORK}" || trap 'rm -rf "${WORK}"' EXIT

# shellcheck source=../lib/fixture.sh
source "${DBFLOW_DIR}/tests/lib/fixture.sh"

failures=0
passes=0

pass() { passes=$((passes + 1)); echo "ok   - $1"; }
fail() { failures=$((failures + 1)); echo "FAIL - $1"; if [[ -n "${2:-}" ]]; then echo "       $2"; fi; }

assert_eq() {
  local name=$1 expected=$2 actual=$3
  if [[ "${expected}" == "${actual}" ]]; then pass "${name}"; else fail "${name}" "$(printf 'expected:\n%s\n       got:\n%s' "${expected}" "${actual}")"; fi
}

assert_ne() {
  local name=$1 unexpected=$2 actual=$3
  if [[ "${unexpected}" != "${actual}" ]]; then pass "${name}"; else fail "${name}" "both are:
${actual}"; fi
}

assert_contains() {
  local name=$1 needle=$2 haystack=$3
  if [[ "${haystack}" == *"${needle}"* ]]; then pass "${name}"; else fail "${name}" "'${needle}' not found in: ${haystack}"; fi
}

# run <project> <command>... : in the project, no terminal; sets $out and $rc
run() {
  local project=$1
  shift
  out="$(cd "${project}" && "$@" 2>&1 < /dev/null)"
  rc=$?
}

# make_project <name> <case-file> : a git project generated like the
# harness's step 1 (without the DB), on branch develop; prints its path
make_project() {
  local case_file=$2 project="${WORK}/$1"
  mkdir -p "${project}"
  git init -q -b develop "${project}"
  ln -s "${DBFLOW_DIR}" "${project}/.dbFlow"
  (cd "${project}" && env -i PATH="${PATH}" HOME="${HOME}" TERM=dumb \
     wiz_project_mode="$(case_value "${case_file}" PROJECT_MODE)" wiz_conn_mode=SQLNET \
     wiz_build_branch=build wiz_create_changelogs=N wiz_depot_path=_depot wiz_stage=develop \
     wiz_sqlcli=sqlplus wiz_logpath=_log wiz_clear_schema_on_init=NO \
     wiz_db_tns=localhost:1521/freepdb1 wiz_db_admin_user=sys \
     wiz_db_app_user="$(case_value "${case_file}" DB_APP_USER)" wiz_db_app_pwd=x \
     bash .dbFlow/setup.sh -g "$(case_value "${case_file}" PROJECT)" -w > /dev/null 2>&1 < /dev/null)
  echo "${project}"
}

# git_commit <project> <message>
git_commit() {
  git -C "$1" add -A && git -C "$1" -c user.name=t -c user.email=t@t.invalid commit -q -m "$2"
}

# expected_files <hook> : the files the post hook expects, one per line
expected_files() {
  sed -n "s/^ *, *'\(.*\)'$/\1/p; s/^ *'\(.*\)'$/\1/p" "$1"
}

# called_files <dir> <mode> <folder> <rest-folder> : the generated files the
# build in <dir> calls in the schema of <folder>, in order: the schema install
# file of the folder, then, when <rest-folder> is given, the REST install
# file of that rest/ folder (. outside FLEX)
called_files() {
  local dir=$1 mode=$2 folder=$3 rest=$4 restfile prefix=rest/
  sed -n 's/^Prompt >>> \(.*dbflow_test.*\)$/\1/p' "${dir}/db/${folder}/${mode}_${folder}_"*.sql
  if [[ -n "${rest}" ]]; then
    restfile="$(ls "${dir}/rest/${rest}/rest_${mode}_"*.sql)"
    [[ ${rest} == "." ]] || prefix="rest/${rest}/"
    sed -n "s|^Prompt \.\.\. \(.*dbflow_test.*\)$|${prefix}\1|p" "${restfile}"
  fi
}

# recorded_files <dir> : stdin the files called in the build in <dir>, one per
# line; prints what each inserts into DBFLOW_TEST, so what the post hook reads
recorded_files() {
  local dir=$1 file
  while IFS= read -r file; do
    sed -n "s/^insert into dbflow_test .*, '\([^']*\)');$/\1/p" "${dir}/${file}"
  done
}

# label_case_file : single-sqlnet-sqlplus with a DB_APP_USER other than the
# project, so the schema folder is only a label (docs/adr/0007); prints its path
label_case_file() {
  local file="${WORK}/single-label.env"
  sed 's/^DB_APP_USER=.*/DB_APP_USER=t_single_user/' "${DBFLOW_DIR}/tests/cases/single-sqlnet-sqlplus.env" > "${file}"
  echo "${file}"
}

# rest_folder_of <case-file> <folder> : the rest/ folder whose REST files are
# installed with the schema of <folder>: . for the app folder outside FLEX,
# rest/<schema> in FLEX; nothing for the other folders
rest_folder_of() {
  local case_file=$1 folder=$2 app_folder
  read -r _ _ app_folder <<< "$(fixture_folders "${case_file}")"
  [[ ${folder} == "${app_folder}" ]] || return 0
  if [[ $(case_value "${case_file}" PROJECT_MODE) == "FLEX" ]]; then
    echo "${folder#[0-9]*_}"
  else
    echo "."
  fi
}

# build_snapshot <project> <build-mode> <version> [build.sh args]... : builds
# with build.sh --<build-mode> --version <version> and extracts the build;
# prints the folder it is extracted to
build_snapshot() {
  local project=$1 build_mode=$2 version=$3 dir
  shift 3
  run "${project}" bash .dbFlow/build.sh "--${build_mode}" --version "${version}" "$@"
  [[ ${rc} -eq 0 ]] || { echo "${out}" | tail -15 >&2; return 1; }
  dir="${project}-build-${version}"
  mkdir -p "${dir}"
  tar -xzf "${project}/_depot/develop/${build_mode}_${version}.tar.gz" -C "${dir}"
  echo "${dir}"
}

# render_and_gentest <name> <case-file> <project> <fixture-version> :
# renders the fixture version, runs gentest.sh on it and commits it
render_and_gentest() {
  local name=$1 case_file=$2 project=$3 version=$4 apex_install apex_before
  fixture_render "${version}" "${case_file}" "${project}" > /dev/null || { fail "${name} ${version}: fixture_render"; return 1; }
  apex_install="$(cd "${project}" && ls apex/*/install.sql apex/*/*/*/install.sql 2> /dev/null | head -n 1)"
  apex_before="$(cat "${project}/${apex_install}")"

  out="$(fixture_gentest "${version}" "${case_file}" "${project}" 2>&1)"
  rc=$?
  assert_eq "${name} ${version}: fixture_gentest (gentest.sh --hooks) exits 0" "0" "${rc}"
  [[ ${rc} -eq 0 ]] || { echo "${out}"; return 1; }
  assert_eq "${name} ${version}: the APEX app's install.sql is unchanged" "${apex_before}" "$(cat "${project}/${apex_install}")"

  git_commit "${project}" "${version}"
}

# check_schema <label> <project> <build> <build-mode> <folder> <rest-folder> :
# the hooks of the schema of <folder>, and that the build calls the files its
# post hook expects
check_schema() {
  local label=$1 project=$2 build=$3 build_mode=$4 folder=$5 rest=$6
  local schema="${folder#[0-9]*_}" hook expected called
  hook="${project}/.hooks/post/${build_mode}/dbflow_test_${schema}.sql"
  if [[ ! -f ${hook} ]]; then
    fail "${label}: post hook .hooks/post/${build_mode}/dbflow_test_${schema}.sql written"
    return
  fi
  assert_contains "${label}: the post hook of ${schema} raises ORA-20002 on a difference" \
    "raise_application_error(-20002" "$(cat "${hook}")"
  [[ -f "${project}/.hooks/pre/dbflow_test_${schema}.sql" ]] && pass "${label}: pre hook creates dbflow_test in ${schema}" \
    || fail "${label}: pre hook .hooks/pre/dbflow_test_${schema}.sql written"
  # on a RAC each instance takes identity values from its own cache, so the
  # post hook's sort only follows the call order with ORDER (#146)
  assert_eq "${label}: the pre hook of ${schema} creates dft_id as an ordered identity" "1" \
    "$(grep -cE '^[[:space:]]*dft_id[[:space:]]+number[[:space:]]+generated[[:space:]]+always[[:space:]]+as[[:space:]]+identity[[:space:]]*\(order\)' \
      "${project}/.hooks/pre/dbflow_test_${schema}.sql" 2> /dev/null)"
  assert_contains "${label}: the post hook of ${schema} sorts the calls by dft_id" \
    "order by dft_id;" "$(cat "${hook}")"

  expected="$(expected_files "${hook}")"
  called="$(called_files "${build}" "${build_mode}" "${folder}" "${rest}")"
  assert_eq "${label}: build.sh calls the files the post hook of ${schema} expects, in order" "${expected}" "${called}"
  assert_eq "${label}: the files called insert the paths the post hook of ${schema} expects" \
    "${expected}" "$(recorded_files "${build}" <<< "${called}")"
  if [[ -n ${rest} ]]; then
    assert_contains "${label}: REST is covered in ${schema}" "/modules/" "${expected}"
  fi
}

# check_case <name> <case-file> : the whole flow for one test case
check_case() {
  local name=$1 case_file=$2 project version build_mode build folder other
  project="$(make_project "${name}" "${case_file}")"

  for version in v1 v2; do
    render_and_gentest "${name}" "${case_file}" "${project}" "${version}" || return
    if [[ ${version} == v1 ]]; then
      git -C "${project}" tag v1
      build_mode=init build="$(build_snapshot "${project}" init 1.0.0)"
    else
      build_mode=patch build="$(build_snapshot "${project}" patch 2.0.0 --start v1)"
    fi
    assert_eq "${name} ${version}: build.sh --${build_mode} exits 0" "0" "$?"

    for folder in $(fixture_folders "${case_file}" | tr ' ' '\n' | awk '!seen[$0]++'); do
      check_schema "${name} ${version}" "${project}" "${build}" "${build_mode}" "${folder}" "$(rest_folder_of "${case_file}" "${folder}")"
    done

    # the hook of the other mode is gone, so it cannot check this deployment
    other=init
    [[ ${build_mode} == init ]] && other=patch
    assert_eq "${name} ${version}: no post hook for --${other} left" "" "$(ls "${project}/.hooks/post/${other}" 2> /dev/null)"
  done

  # FLEX: the files are in the prefixed folders, none in a folder named like the schema
  if [[ $(case_value "${case_file}" PROJECT_MODE) == "FLEX" ]]; then
    read -r _ _ app_schema <<< "$(fixture_schemas "${case_file}")"
    assert_eq "${name}: no folder db/<schema> without the prefix" "" \
      "$(cd "${project}/db" && ls -d "${app_schema}" "${app_schema%_app}_data" 2> /dev/null)"
  fi
}

# check_mutations <case-file> : a generated file removed, or two swapped,
# before the build makes what the post hook reads differ from what it expects
check_mutations() {
  local case_file=$1 project folder dir build expected called
  project="$(make_project mutations "${case_file}")"
  render_and_gentest mutations "${case_file}" "${project}" v1 || return
  read -r _ _ folder <<< "$(fixture_folders "${case_file}")"
  dir="${project}/db/${folder}"
  expected="$(expected_files "${project}/.hooks/post/init/dbflow_test_${folder}.sql")"

  # two swapped: build.sh calls the same paths, but each inserts the other's
  mv "${dir}/views/init_dbflow_test.sql" "${WORK}/swap.sql"
  mv "${dir}/sources/packages/init_dbflow_test.sql" "${dir}/views/init_dbflow_test.sql"
  mv "${WORK}/swap.sql" "${dir}/sources/packages/init_dbflow_test.sql"
  git_commit "${project}" swapped
  build="$(build_snapshot "${project}" init 1.0.1)"
  called="$(called_files "${build}" init "${folder}" .)"
  assert_eq "mutations: two swapped files are still called in the expected order" "${expected}" "${called}"
  assert_ne "mutations: the post hook reads other paths than it expects when two files are swapped" \
    "${expected}" "$(recorded_files "${build}" <<< "${called}")"

  # one removed: build.sh does not call it
  rm "${dir}/views/init_dbflow_test.sql"
  git_commit "${project}" removed
  build="$(build_snapshot "${project}" init 1.0.2)"
  called="$(called_files "${build}" init "${folder}" .)"
  assert_ne "mutations: build.sh calls other files than the post hook expects when one is removed" "${expected}" "${called}"
  assert_eq "mutations: only the removed file is missing" "db/${folder}/views/init_dbflow_test.sql" \
    "$(diff <(echo "${expected}") <(echo "${called}") | sed -n 's/^< //p')"
}

check_case single-sqlnet-sqlplus "${DBFLOW_DIR}/tests/cases/single-sqlnet-sqlplus.env"
check_case single-label "$(label_case_file)"
check_case multi-sqlnet-sqlplus "${DBFLOW_DIR}/tests/cases/multi-sqlnet-sqlplus.env"
check_case flex-sqlnet-sqlplus "${DBFLOW_DIR}/tests/cases/flex-sqlnet-sqlplus.env"
check_mutations "${DBFLOW_DIR}/tests/cases/single-sqlnet-sqlplus.env"

echo
echo "${passes} passed, ${failures} failed"
[[ ${failures} -eq 0 ]]
