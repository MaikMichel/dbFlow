#!/usr/bin/env bash
# gentest.sh: path coverage for dbFlow (maintainer tool, see tests/README.md).
#
# Writes a file into every folder dbFlow scans in the given mode (SCAN_PATHES
# of define_folders, in each schema folder of db/), with --hooks also into
# each folder's pre and post hook folders, and into every rest/ folder. Each
# file inserts its own path into the table DBFLOW_TEST of its schema. A global
# pre hook creates that table, a global post hook per mode compares the files
# called with the expected ones and raises ORA-20002 with the first difference,
# so a file called twice, missing or out of order fails the deployment.
#
# Run it in the project root, then commit and build. The files of the other
# mode are removed, so --init and --patch can follow each other on a branch.
# APEX applications are left alone. No utPLSQL needed.

# get required functions and vars
source ./.dbFlow/lib.sh

# set project-settings from build.env if exists
if [[ -e ./build.env ]]; then
  source_build_env ./build.env
fi

usage() {
  echo -e "${BWHITE}${0}${NC} - generate files to be build and applied for testing dbFlow"
  echo ""
  echo -e "${BWHITE}Usage:${NC}"
  echo -e "  $0 --init"
  echo -e "  $0 --patch"
  echo ""
  echo -e "${BWHITE}Options:${NC}"
  echo -e "  -h | --help             - Show this screen"
  echo -e "  -i | --init             - Flag to build all files relevant for an initial deployment "
  echo -e "  -p | --patch            - Flag to build only files relevant for an patch deployment "
  echo -e "                            This will apply on top of the initial created files"
  echo -e "  -k | --hooks            - Option to create files in all schema object folder hooks"
  echo ""
  echo -e "${BWHITE}Examples:${NC}"
  echo -e "  $0 --init"
  echo -e "  $0 --init --hooks"
  echo -e "  $0 --patch"
  echo -e "  $0 --patch --hooks"

  exit 1
}

function check_params() {
  local h="" i="" p=""
  hooks="n"

  while getopts_long 'dhipk debug help init patch hooks' OPTKEY "${@}"; do
      case ${OPTKEY} in
          'd'|'debug')
              ;;
          'h'|'help')
              h=y
              ;;
          'i'|'init')
              i=y
              ;;
          'p'|'patch')
              p=y
              ;;
          'k'|'hooks')
              hooks="y"
              ;;
          '?')
              echo_error "INVALID OPTION -- ${OPTARG}" >&2
              usage
              ;;
          ':')
              echo_error "MISSING ARGUMENT for option -- ${OPTARG}" >&2
              usage
              ;;
          *)
              echo_error "UNIMPLEMENTED OPTION -- ${OPTKEY}" >&2
              usage
              ;;
      esac
  done

  # help first
  if [[ ${h} == "y" ]]; then
    usage
  fi

  # init or patch, not both
  if [[ -z ${i} ]] && [[ -z ${p} ]]; then
    echo_error "Missing build mode, init or patch using flags -i or -p"
    usage
  fi

  if [[ ${i} == "y" ]] && [[ ${p} == "y" ]]; then
    echo_error "Build mode can only be init or patch, not both"
    usage
  fi

  if [[ ${i} == "y" ]]; then
    mode="init"
    unmode="patch"
  else
    mode="patch"
    unmode="init"
  fi
}

# test_file_base <path> : the base name of the generated file in a scan path.
# In tables_ddl it must not match the one in tables: build.sh skips a table
# file that has a tables_ddl file of the same name in a patch, and drops the
# tables_ddl files of a new table file.
function test_file_base() {
  if [[ $1 == "tables/tables_ddl" || $1 == "tables/tables_ddl/"* ]]; then
    echo "dbflow_test_ddl"
  else
    echo "dbflow_test"
  fi
}

# write_test_file <dir> <base> <mainfolder> <schema> : writes <dir>/<mode>_<base>.sql,
# which inserts its own path, removes the file of the other mode, and adds the
# path to EXPECTED
function write_test_file() {
  local dir=$1 base=$2 mainfolder=$3 schema=$4
  local file="${dir}/${mode}_${base}.sql"

  mkdir -p "${dir}"
  rm -f "${dir}/${unmode}_${base}.sql"

  # the commit is the last statement: dbFlow runs each REST file with a / after
  # it, which runs the statement in the buffer again
  {
    echo "insert into dbflow_test (dft_mode, dft_mainfolder, dft_schema, dft_file) values ('${mode}', '${mainfolder}', '${schema}', '${file}');"
    echo "commit;"
  } > "${file}"

  EXPECTED+=( "${file}" )
}

# write_pre_hook <schema> : the global pre hook that creates DBFLOW_TEST in
# <schema>; it runs in both modes. Removes the files of older gentest versions.
function write_pre_hook() {
  local schema=$1
  mkdir -p ".hooks/pre"
  rm -f ".hooks/pre/init/test_${schema}.sql" ".hooks/pre/patch/test_${schema}.sql" ".hooks/post/utest_${schema}.sql"
  cat ".dbFlow/scripts/test/tbl_dbflow_test.sql" > ".hooks/pre/dbflow_test_${schema}.sql"
}

# write_post_hook <schema> : the global post hook of this mode that compares
# the files called in <schema> with EXPECTED and raises ORA-20002 with the first
# difference
function write_post_hook() {
  local schema=$1
  local file=".hooks/post/${mode}/dbflow_test_${schema}.sql"
  local i

  mkdir -p ".hooks/post/${mode}"
  rm -f ".hooks/post/${unmode}/dbflow_test_${schema}.sql"

  {
    echo "-- generated by .dbFlow/gentest.sh --${mode}: the files dbFlow must call in ${schema}, in this order"
    echo "declare"
    echo "  type t_files is table of varchar2(2000);"
    echo "  l_expected t_files := t_files("
    for (( i = 0; i < ${#EXPECTED[@]}; i++ )); do
      if [[ ${i} -eq 0 ]]; then
        echo "      '${EXPECTED[${i}]}'"
      else
        echo "    , '${EXPECTED[${i}]}'"
      fi
    done
    echo "  );"
    cat <<'EOF'
  l_called   t_files;
begin
  select dft_file
    bulk collect into l_called
    from dbflow_test
   order by dft_id;

  for i in 1 .. greatest(l_expected.count, l_called.count) loop
    if i > l_called.count then
      raise_application_error(-20002, 'gentest: call ' || i || ' should be ' || l_expected(i) || ', but only ' || l_called.count || ' of ' || l_expected.count || ' files were called');
    elsif i > l_expected.count then
      raise_application_error(-20002, 'gentest: call ' || i || ' is ' || l_called(i) || ', but only ' || l_expected.count || ' files are expected');
    elsif l_called(i) != l_expected(i) then
      raise_application_error(-20002, 'gentest: call ' || i || ' should be ' || l_expected(i) || ', but is ' || l_called(i));
    end if;
  end loop;

  dbms_output.put_line('gentest: all ' || l_expected.count || ' files called once, in order');
end;
/
EOF
  } > "${file}"
}

# rest_folders <schema> : the rest/ folders whose REST files dbFlow installs in
# <schema>: rest itself outside FLEX (in APP_SCHEMA), rest/<schema> in FLEX
function rest_folders() {
  local schema=$1
  if [[ ${PROJECT_MODE} == "FLEX" ]]; then
    [[ ! -d "rest/${schema}" ]] || echo "rest/${schema}"
  elif [[ -d rest ]] && [[ ${schema} == "${APP_SCHEMA}" ]]; then
    echo "rest"
  fi
}

# check_rest_schemas : in FLEX, every rest/<schema> needs a schema folder in
# db/, whose global pre hook creates DBFLOW_TEST in that schema
function check_rest_schemas() {
  local d s found
  [[ ${PROJECT_MODE} == "FLEX" && -d rest ]] || return 0
  for d in $(find rest -maxdepth 1 -mindepth 1 -type d | sort -f); do
    found="n"
    for s in "${DBSCHEMAS[@]}"; do
      [[ $(basename "${d}") != "${s}" ]] || found="y"
    done
    if [[ ${found} == "n" ]]; then
      echo_error "${d}: there is no schema folder db/[<nn>_]$(basename "${d}"), so gentest.sh cannot check its REST files"
      exit 1
    fi
  done
}

function gen_scripts() {
  local folder schema path restdir restpath dir

  check_rest_schemas

  # one schema per folder of db/; FLEX folders may have a number prefix
  for folder in "${DBFOLDERS[@]}"
  do
    schema=$(get_schema_from_folder_name "${folder}")
    echo "processing folder: db/${folder} (schema ${schema})"
    EXPECTED=()

    write_pre_hook "${schema}"

    # every path in the order dbFlow scans it
    for path in "${SCAN_PATHES[@]}"
    do
      # pre folder hooks (something like db/<folder>/.hooks/pre/tables)
      if [[ ${hooks} == "y" ]] && [[ ${path} != ".hooks/"* ]]; then
        write_test_file "db/${folder}/.hooks/pre/${path}" "$(test_file_base "${path}")" db "${schema}"
      fi

      write_test_file "db/${folder}/${path}" "$(test_file_base "${path}")" db "${schema}"

      # post folder hooks (something like db/<folder>/.hooks/post/tables)
      if [[ ${hooks} == "y" ]] && [[ ${path} != ".hooks/"* ]]; then
        write_test_file "db/${folder}/.hooks/post/${path}" "$(test_file_base "${path}")" db "${schema}"
      fi
    done

    # REST is installed after all schema folders, in the order of rest_array
    # in build.sh; a module is a folder in modules/
    for restdir in $(rest_folders "${schema}")
    do
      echo "processing REST folder: ${restdir}"
      for restpath in access/roles access/privileges access/mapping modules
      do
        dir="${restdir}/${restpath}"
        [[ ${restpath} != "modules" ]] || dir="${dir}/dbflow_test"
        write_test_file "${dir}" dbflow_test rest "${schema}"
      done
    done

    write_post_hook "${schema}"
  done
}


# validate params
check_params "$@"

# the schema folders below db/
define_folders_and_schemas

# the branch, as build.sh gets it: it scans the folders of this branch
branch=$(git branch --show-current)

# set all folder names which has to be parsed for files to deploy in array SCAN_PATHES
define_folders "${mode}" "${branch}"

echo "mode: ${mode}"
gen_scripts
