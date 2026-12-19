#!/usr/bin/env bash
# Unit tests for gentest.sh (#66): the path coverage the harness writes into
# each fixture snapshot. For SINGLE, MULTI and FLEX it generates a project,
# renders the fixture (v1, then v2), runs gentest.sh --init --hooks (v1) and
# --patch --hooks (v2), and builds with build.sh as the harness does. The
# files build.sh calls must be exactly the ones the post hook of each schema
# expects, in the same order; that is what the hook compares in the DB.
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

# make_project <case> : a git project generated like the harness's step 1
# (without the DB), on branch develop; prints its path
make_project() {
  local case_file="${DBFLOW_DIR}/tests/cases/$1.env" project
  project="${WORK}/$1"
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

# check_case <case> : the whole flow for one test case
check_case() {
  local case=$1 case_file="${DBFLOW_DIR}/tests/cases/$1.env" project folders schemas
  local data_folder logic_folder app_folder app_schema mode rest_folder folder schema hook
  local apex_install apex_before depot
  mode="$(case_value "${case_file}" PROJECT_MODE)"
  project="$(make_project "${case}")"
  read -r data_folder logic_folder app_folder <<< "$(fixture_folders "${case_file}")"
  read -r _ _ app_schema <<< "$(fixture_schemas "${case_file}")"
  folders="$(printf '%s\n' "${data_folder}" "${logic_folder}" "${app_folder}" | awk '!seen[$0]++')"
  rest_folder=.
  [[ ${mode} != "FLEX" ]] || rest_folder="${app_schema}"
  # SINGLE: the folder is a label, the hooks name it (docs/adr/0007)
  [[ ${mode} != "SINGLE" ]] || app_schema="${app_folder}"

  local version build_mode build_args
  for version in v1 v2; do
    if [[ ${version} == v1 ]]; then
      build_mode=init build_args=(--init --version 1.0.0)
    else
      build_mode=patch build_args=(--patch --version 2.0.0 --start v1)
    fi

    fixture_render "${version}" "${case_file}" "${project}" > /dev/null || { fail "${case} ${version}: fixture_render"; return; }
    apex_install="$(cd "${project}" && ls apex/*/install.sql apex/*/*/*/install.sql 2> /dev/null | head -n 1)"
    apex_before="$(cat "${project}/${apex_install}")"

    out="$(fixture_gentest "${version}" "${case_file}" "${project}" 2>&1)"
    rc=$?
    assert_eq "${case} ${version}: fixture_gentest (gentest.sh --${build_mode} --hooks) exits 0" "0" "${rc}"
    [[ ${rc} -eq 0 ]] || { echo "${out}"; return; }

    assert_eq "${case} ${version}: the APEX app's install.sql is unchanged" "${apex_before}" "$(cat "${project}/${apex_install}")"

    git_commit "${project}" "${version}"
    [[ ${version} != v1 ]] || git -C "${project}" tag v1

    run "${project}" bash .dbFlow/build.sh "${build_args[@]}"
    [[ ${rc} -eq 0 ]] || echo "${out}" | tail -15
    assert_eq "${case} ${version}: build.sh ${build_args[*]} exits 0" "0" "${rc}"
    depot="${WORK}/${case}-${version}"
    mkdir -p "${depot}"
    tar -xzf "${project}/_depot/develop/${build_mode}_"*.tar.gz -C "${depot}"

    while IFS= read -r folder; do
      schema="${folder#[0-9]*_}"
      hook="${project}/.hooks/post/${build_mode}/dbflow_test_${schema}.sql"
      if [[ ! -f ${hook} ]]; then
        fail "${case} ${version}: post hook .hooks/post/${build_mode}/dbflow_test_${schema}.sql written"
        continue
      fi
      assert_contains "${case} ${version}: the post hook of ${schema} raises ORA-20002 on a difference" \
        "raise_application_error(-20002" "$(cat "${hook}")"
      [[ -f "${project}/.hooks/pre/dbflow_test_${schema}.sql" ]] && pass "${case} ${version}: pre hook creates dbflow_test in ${schema}" \
        || fail "${case} ${version}: pre hook .hooks/pre/dbflow_test_${schema}.sql written"

      local rest=""
      [[ ${schema} != "${app_schema}" ]] || rest="${rest_folder}"
      local expected called
      expected="$(expected_files "${hook}")"
      called="$(called_files "${depot}" "${build_mode}" "${folder}" "${rest}")"
      assert_eq "${case} ${version}: build.sh calls the files the post hook of ${schema} expects, in order" "${expected}" "${called}"
      if [[ -n ${rest} ]]; then
        assert_contains "${case} ${version}: REST is covered in ${schema}" "/modules/" "${expected}"
      fi
    done <<< "${folders}"

    # the hook of the other mode is gone, so it cannot check this deployment
    local other=init
    [[ ${build_mode} == init ]] && other=patch
    assert_eq "${case} ${version}: no post hook for --${other} left" "" "$(ls "${project}/.hooks/post/${other}" 2> /dev/null)"
  done

  # FLEX: the files are in the prefixed folders, none in a folder named like the schema
  if [[ ${mode} == "FLEX" ]]; then
    assert_eq "${case}: no folder db/<schema> without the prefix" "" \
      "$(cd "${project}/db" && ls -d "${app_schema}" "${app_schema%_app}_data" 2> /dev/null)"
  fi
}

check_case single-sqlnet-sqlplus
check_case multi-sqlnet-sqlplus
check_case flex-sqlnet-sqlplus

echo
echo "${passes} passed, ${failures} failed"
[[ ${failures} -eq 0 ]]
