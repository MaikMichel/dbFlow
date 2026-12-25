#!/usr/bin/env bash
# echo "Your script args ($#) are: $@"


function usage() {
  printf "${BWHITE}setup [${CYAN}dbFlow${NC}${BWHITE}]${NC} - generate project structure and install dependencies. \n"
  # Tree chars └ ─ ├ ─ │
  echo
  printf "${BWHITE}USAGE${NC}\n"
  printf "  ${0} --generate <project-name> [--envonly]\n"
  printf "  ${0} --install [--force]\n"
  printf "  ${0} --copyto <target-path>\n"
  printf "  ${0} --agents [claude,codex]\n"
  printf "  ${0} --refresh-rest-setup\n"
  echo
  printf "${BWHITE}Options${NC}\n"
  printf "  -h | --help                    - Show this screen\n"
  printf "\n"
  printf "  -g | --generate <project-name> - generates project structure\n"
  printf "                                   project-name is required, other options are read from env\n"
  printf "     └─[ -w | --wizard ]         - do NOT start with a wizard questionare, import from env\n"
  printf "                                   (wiz_* variables, see docs/setup.md; wiz_clear_schema_on_init defaults to\n"
  printf "                                   CLEAR_SCHEMA_ON_INIT from apply.env or the environment, else NO)\n"
  printf "     └─[ -e | --envonly ]        - option on generate, to create only environment files\n"
  printf "\n"
  printf "  -i | --install                 - installs project dependencies to db\n"
  printf "     └─[ -f | --force ]          - features will be reinstalled if exists\n"
  printf "                                 - ${RED}schemas/users will be dropped and recreated${NC}\n"
  printf "                                 - ${RED}workspace will be dropped and recreated${NC}\n"
  printf "\n"
  printf "  -c | --copyto <target-path>   - copy db/_setup, env files, and .dbFlow to target\n"
  printf "\n"
  printf "  -a | --apply                   - Generate and write apply.env only\n"
  printf "     └─[ -w | --wizard ]         - do NOT start with a wizard questionare, import from env\n"
  printf "                                   (wiz_* variables, see docs/setup.md; wiz_clear_schema_on_init defaults to\n"
  printf "                                   CLEAR_SCHEMA_ON_INIT from apply.env or the environment, else NO)\n"
  printf "\n"
  printf "  --agents [claude,codex]        - install or refresh the dbFlow agent skills and the routing block\n"
  printf "                                   claude: .claude/skills/ and CLAUDE.md, codex: .agents/skills/ and AGENTS.md\n"
  printf "                                   without a value it asks (default both), in CI mode it takes both\n"
  printf "\n"
  printf "  --refresh-rest-setup           - rewrite db/_setup/rest_compile/ from .dbFlow for the mode in REST_USES_OAUTH\n"
  printf "                                   (install.sql or install_no_oauth.sql, plus readme.md)\n"
  printf "\n"
  printf "${PURPLE}Flex-Mode helpers${NC}\n"
  printf "  -s | --add_schema <schema-name>    - add schema folder to apex, db, rest and _setup incl. install-file\n"  printf "\n"
  printf "  -p | --add_workspace <schema-name> - add workspace folder to apex and _setup incl. install-files\n"
  echo
  printf "${BWHITE}Examples:${NC}\n"
  printf "  ${0} --generate mytest\n"
  printf "  ${0} --install\n"
  printf "  ${0} --copyto \"../instances/build\"\n"
  printf "  ${0} --agents\n"
  printf "  ${0} --agents claude\n"
  echo
  echo
  exit $1
}

# get required functions and vars
source ./.dbFlow/lib.sh

# choose CLI to call
SQLCLI=${SQLCLI:-sqlplus}

# project settings (build.env) and target environment (apply.env), if exist
load_project_env

if [[ -e ./apply.env ]]; then
  validate_passes
fi


# name of setup directory
targetpath="db/_setup"
basepath=$(pwd)


# array of subdirectories inside $targetpath to scan for executables (sh/sql)
array=( tablespaces directories users features workspaces acls )
DBFLOW_AGENT_SKILLS_SOURCE=".dbFlow/docs/agents/skills"
DBFLOW_ROUTING_BLOCK=".dbFlow/docs/agents/routing-block.md"
DBFLOW_ROUTING_START="<!-- dbFlow:BEGIN skills -->"
DBFLOW_ROUTING_END="<!-- dbFlow:END skills -->"
# the markers of the AGENTS.md block before 4.0.0, replaced by the routing block
DBFLOW_AGENTS_OLD_START="<!-- dbFlow:BEGIN exec-sql -->"
DBFLOW_AGENTS_OLD_END="<!-- dbFlow:END exec-sql -->"

function notify() {
    [[ ${1} = 0 ]] || echo ❌ EXIT "${1}"
    # you can notify some external services here,
    # ie. Slack webhook, Github commit/PR etc.
    remove2envsql
}

trap '(exit 130)' INT
trap '(exit 143)' TERM
trap 'rc=$?; notify $rc; exit $rc' EXIT

function check_vars() {
  # validate parameters
  do_exit="NO"

  if [[ -z $DB_TNS ]]; then
    echo_error "TNS not defined"
    do_exit="YES"
  fi

  ####
  if [[ ${do_exit} == "YES" ]]; then
    echo_warning "aborting"
    exit 1;
  fi

}

function print2envsql() {
  echo define project="${PROJECT}" > "${targetpath}/env.sql"

  if [[ -n ${APP_SCHEMA} ]]; then
    echo define app_schema="${APP_SCHEMA}" >> "${targetpath}/env.sql"
  fi
  if [[ -n ${DATA_SCHEMA} ]]; then
    echo define data_schema="${DATA_SCHEMA}" >> "${targetpath}/env.sql"
  fi
  if [[ -n ${LOGIC_SCHEMA} ]]; then
    echo define logic_schema="${LOGIC_SCHEMA}" >> "${targetpath}/env.sql"
  fi
  if [[ -n ${WORKSPACE} ]]; then
    echo define workspace="${WORKSPACE}" >> "${targetpath}/env.sql"
  fi
  if [[ -n ${DB_APP_PWD} ]]; then
    echo define db_app_pwd="${DB_APP_PWD}" >> "${targetpath}/env.sql"
  fi

  echo define db_app_user="${DB_APP_USER}" >> "${targetpath}/env.sql"

  if [[ ${DB_ADMIN_USER} != "sys" ]]; then
    echo define deftablespace=data >> "${targetpath}/env.sql"
  else
    echo define deftablespace=users >> "${targetpath}/env.sql"
  fi
}

function show_generate_summary() {
  local env_only=$2
  local local_conn_mode
  # target environment
  load_project_env
  local_conn_mode=$(normalize_conn_mode "${CONN_MODE:-SQLNET}")


  log_file="readme.md"
  if [[ ! -f ${log_file} ]]; then
    touch "${log_file}.colored"
    exec &> >(tee -a "${log_file}.colored")
  fi

  echo
  printf "# Project - ${BWHITE}$PROJECT${NC}\n"
  echo
  printf "Your project **${BWHITE}$PROJECT${NC}** has been ${GREEN}successfully${NC} created. \n"
  if [[ ${env_only} == "NO" ]]; then
    printf "Scripts have been added inside directory: \`${CYAN}db/_setup${NC}\` that allow you \n"
    printf "to create the respective schemas, workspaces as well as ACLs and features, as long \n"
    printf "as you specified them during the configuration. \n"
  fi
  echo
  printf "${BWHITE}${PROJECT} - directory structure${NC}\n"
  echo "\`\`\`"
  if [[ ${env_only} == "NO" ]]; then
  printf "|-- %-22b %b\n" "${DEPOT_PATH}" ">> Path to store your build artifacts"
  printf "|-- %-22b %b\n" "${LOG_PATH}"   ">> Path to store installation logs and artifacts to"
  fi
  printf "|-- ${CYAN}%-22b${NC} %b\n" ".dbFlow" ">> ${CYAN}dbFlow itself${NC}"
  if [[ ${env_only} == "NO" ]]; then
  printf "|-- %-22b %b\n" ".hooks" ">> Scripts/Tasks to run pre or post deployment"
  printf "|-- %-22b %b\n" "apex" ">> APEX applications in subfolders (f123)"
  if [[ ${PROJECT_MODE} = "FLEX" ]]; then
    printf "|   %-22b %b\n" "|-- ${PROJECT}_app" ">> Example DB Schema assigned to workspace"
    printf "|   %-22b %b\n" "|   |-- ${PROJECT}" ">> Example Workspace assigned to apps"
    printf "|   %-22b %b\n" "|   |   |-- f123" ">> Example Application 123 as subfolder"
  fi
  printf "|-- %-22b %b\n" "db" ">> All DB Schemas used"
  printf "|   %-22b %b\n" "|-- _setup" ">> Scripts to create schemas, features, ${BORANGE}workspaces${NC}, ..."
  printf "|   %-22b %b\n" "|-- .hooks" ">> Scripts/Tasks to run pre or post db schema deployments"
  if [[ ${PROJECT_MODE} != "FLEX" ]]; then
    if [[ -d db/${PROJECT}_logic ]]; then
      printf "|   %-22b %b\n" "|-- ${PROJECT}_data" ">> DB Schema responsible for data in project mode MULTI (3 tier)"
      printf "|   %-22b %b\n" "|-- ${PROJECT}_logic" ">> DB Schema responsible for logic in project mode MULTI (3 tier)"
      printf "|   %-22b %b\n" "|-- ${PROJECT}_app" ">> DB Schema responsible for app in project mode MULTI (3 tier)"
    else
      printf "|   %-22b %b\n" "|-- ${PROJECT}" ">> The DB schema in project mode SINGLE"
    fi
  else
  printf "|   %-22b %b\n" "|-- ${PROJECT}_app" ">> Example DB schema in project mode FLEX"
  fi
  printf "|-- %-22b %b\n" "reports" ">> Place all your binaries for upload in a seperate folder here"
  printf "|-- %-22b %b\n" "rest" ">> REST Modules"
  if [[ ${PROJECT_MODE} != "FLEX" ]]; then
    printf "|   %-22b %b\n" "|-- access" ">> Place all your privileges, roles and clients here (plsql)"
    printf "|   %-22b %b\n" "|-- modules" ">> The REST modules inside seperate folders"
  else
    printf "|   %-22b %b\n" "|-- schema" ">> DB Schema responible for running this RESTservice"
    printf "|   %-22b %b\n" "|   |-- access" ">> Place all your privileges, roles and clients here (plsql)"
    printf "|   %-22b %b\n" "|   |-- module" ">> The REST modules in subfolders (api)"
  fi
  printf "|-- %-22b %b\n" "static" ">> StaticFiles used to uploads go here (managed by dbFlux)"
  fi
  printf "%-26b %b\n" "apply.env" ">> Environment configuration added to .gitignore"
  printf "%-26b %b\n" "build.env" ">> Project configuration"
  echo "\`\`\`"
  echo
  if [[ ${env_only} == "NO" ]]; then
    if [[ ${local_conn_mode} == "SQLNET" ]]; then
      printf "To execute the installation just run: ${CYAN}\`.dbFlow/setup.sh --install\`${NC}\n"
    else
      printf "This project is configured with ${BWHITE}CONN_MODE=REST${NC}. ${CYAN}\`.dbFlow/setup.sh --install\`${NC} is not available for REST targets.\n"
      printf "You need to install rest_compile package and REST services. Just upload and run the file db/_setup/rest_compile/$(rest_compile_install_script) on your workspace\n"
    fi
  else
  printf "This was an environment only generation. This is meant for environments you are\n"
  printf "not allowed to install your initial setup on your own. For example create users\n"
  printf "and install features. \n"
  printf "To apply any patch you built run e.g. ${CYAN}.dbFlow/apply.sh --patch --version 1.2.3${NC}\n"
  fi
  echo
  printf ">For your daily work I recommend the use of the extension: \n"
  printf ">${BLBACK}**dbFlux** - https://marketplace.visualstudio.com/items?itemName=MaikMichel.dbflow${NC}\n"
  printf ">\n"
  printf ">For more information refer to readme: \`${CYAN}.dbFlow/readme.md${NC}\`\n"
  echo
  printf "To configure changelog settings, just modify corresponding parameters in \`${BWHITE}build.env${NC}\`\n"
  echo
  if [[ ${local_conn_mode} == "REST" ]]; then
    print_rest_manual_prepare_hint
    echo
  fi
  if [[ ${env_only} == "NO" ]]; then
    if [[ ${PROJECT_MODE} != "FLEX" ]]; then
      printf "${BORANGE}Keep in mind that the script to create the workspace **${BWHITE}$PROJECT${NC}${BORANGE}** will drop the one with the same name!${NC}\n"
    else
      printf "${BORANGE}As you have choosen a flex project, you have now the option to add schemas or workspaces on your own. Just use:${NC}\n"
      printf "${CYAN}.dbFlow/setup --add_workspace \"workspace_name\"${NC}\n"
      printf "${CYAN}.dbFlow/setup --add_schema \"schema_name\"${NC}\n"
    fi
  fi

  if [[ -f "${log_file}.colored" ]]; then
    cat "${log_file}.colored" | sed -r "s/\x1B\[([0-9]{1,3}((;[0-9]{1,3})*)?)?[m|K]//g" > "${log_file}"
    rm "${log_file}.colored"

    cat ".dbFlow/read_part.md" >> "${log_file}"
  fi
}


function remove2envsql() {
  rm -f "${basepath}/${targetpath}/env.sql"
}

# normalize_conn_mode <mode>
# Prints SQLNET or REST (any case in, empty means CONN_MODE, else SQLNET).
# Prints nothing for an unknown mode: the one list of valid connection modes.
function normalize_conn_mode() {
  local raw_mode=${1:-"${CONN_MODE:-SQLNET}"}

  raw_mode=$(echo "${raw_mode}" | tr '[:lower:]' '[:upper:]')

  case "${raw_mode}" in
    "SQLNET"|"REST")
      echo "${raw_mode}"
      ;;
  esac
}

# normalize_project_mode <mode>
# Prints SINGLE, MULTI or FLEX for S, M, F or the word (any case).
# Prints nothing for an unknown or empty mode: the one list of valid project modes.
function normalize_project_mode() {
  local raw_mode
  raw_mode=$(echo "${1}" | tr '[:lower:]' '[:upper:]')

  case "${raw_mode}" in
    "S"|"SINGLE")
      echo "SINGLE"
      ;;
    "M"|"MULTI")
      echo "MULTI"
      ;;
    "F"|"FLEX")
      echo "FLEX"
      ;;
  esac
}

# default_changelog_schema <project_mode> <project_name>
# The schema changelogs are processed with when none is given:
# SINGLE uses the one schema, MULTI and FLEX use <project_name>_app.
function default_changelog_schema() {
  if [[ $(toLowerCase "${1:0:1}") == "s" ]]; then
    echo "${2}"
  else
    echo "${2}_app"
  fi
}

# normalize_sqlcli <value>
# The command that runs the SQL scripts. The executable of SQLcl is "sql", but
# people (and the dbFlux 5.7.1 wizard) call it sqlcl. Any other value, such as
# a path, is printed as it is.
function normalize_sqlcli() {
  if [[ $(toLowerCase "$1") == "sqlcl" ]]; then echo "sql"; else echo "$1"; fi
}

function normalize_yes_no() {
  local raw_value=${1:-"NO"}

  raw_value=$(echo "${raw_value}" | tr '[:lower:]' '[:upper:]')

  case "${raw_value}" in
    "Y"|"YES")
      echo "YES"
      ;;
    *)
      echo "NO"
      ;;
  esac
}

function join_by() {
  local delimiter=$1
  shift
  local first="YES"
  local item=""

  for item in "$@"
  do
    if [[ ${first} == "YES" ]]; then
      printf "%s" "${item}"
      first="NO"
    else
      printf "%s%s" "${delimiter}" "${item}"
    fi
  done
}

function get_app_id_map_example() {
  echo "1111:12120,2222:22220"
}

# The default APP_ID_MAP is the one already set (apply.env or environment),
# otherwise none: an identity map from the apex/f* folders would only switch
# off APP_OFFSET (#64).
function resolve_app_id_map_default() {
  echo "${APP_ID_MAP:-}"
}

# Both REST URLs are <url stem>/<path>, where the url stem is
# <ORDS base URL>/<ORDS alias> (#122)
rest_sql_url_path="/dbflow/deploy"
rest_oauth_token_url_path="/oauth/token"

# resolve_rest_url_stem
# Prints <base>/<alias> from REST_SQL_URL, else from REST_OAUTH_TOKEN_URL,
# or nothing when neither ends with its path.
function resolve_rest_url_stem() {
  if [[ "${REST_SQL_URL:-}" == ?*"${rest_sql_url_path}" ]]; then
    echo "${REST_SQL_URL%"${rest_sql_url_path}"}"
  elif [[ "${REST_OAUTH_TOKEN_URL:-}" == ?*"${rest_oauth_token_url_path}" ]]; then
    echo "${REST_OAUTH_TOKEN_URL%"${rest_oauth_token_url_path}"}"
  fi
}

# has_ords_context_root <base> : the base has a path after scheme and host
# (https://host/ords), so the segment after it can be the ORDS alias
function has_ords_context_root() {
  [[ "$1" == *://*/?* ]]
}

# resolve_rest_ords_base_default
# The wizard's default ORDS base URL: the url stem without its last segment.
# An older wizard wrote REST_OAUTH_TOKEN_URL without the alias
# (https://host/ords/oauth/token): when cutting the last segment leaves no
# context root, that segment is the context root and the whole stem the base.
function resolve_rest_ords_base_default() {
  local url_stem
  url_stem=$(resolve_rest_url_stem)

  if has_ords_context_root "${url_stem%/*}"; then
    echo "${url_stem%/*}"
  elif [[ "${url_stem}" == *://?* ]]; then
    echo "${url_stem}"
  fi
}

# resolve_rest_ords_alias_default <app_schema>
# The wizard's default ORDS alias: the last segment of the url stem, else the
# lowercased app schema, as REST is SINGLE only and ORDS names the alias after
# the schema by default.
function resolve_rest_ords_alias_default() {
  local url_stem
  url_stem=$(resolve_rest_url_stem)

  if has_ords_context_root "${url_stem%/*}"; then
    echo "${url_stem##*/}"
  else
    toLowerCase "$1"
  fi
}

# ensure_rest_single_mode <project_mode> [<conn_mode>]
# Without a conn_mode it is taken from wiz_conn_mode, CONN_MODE or SQLNET.
function ensure_rest_single_mode() {
  local effective_project_mode effective_conn_mode
  effective_project_mode=$(normalize_project_mode "${1:-${PROJECT_MODE:-SINGLE}}")
  effective_conn_mode=${2:-$(normalize_conn_mode "${wiz_conn_mode:-${CONN_MODE:-SQLNET}}")}

  if [[ ${effective_conn_mode} == "REST" ]] && [[ ${effective_project_mode} != "SINGLE" ]]; then
    echo_error "CONN_MODE=REST is only supported when PROJECT_MODE=SINGLE"
    exit 1
  fi
}

# copy_rest_compile_setup_files [<REST_USES_OAUTH>]
# Copies the rest_compile install script of the project's mode (install.sql
# with OAuth, install_no_oauth.sql without) and the readme from the submodule
# to db/_setup/rest_compile/, and removes the other mode's script. Users
# upload that copy by hand in SQL Workshop, where .dbFlow/ is hidden
# (docs/adr/0005).
function copy_rest_compile_setup_files() {
  local target_dir="${targetpath}/rest_compile"
  local source_dir=".dbFlow/scripts/setup/rest_compile"
  local script other_script

  script=$(rest_compile_install_script "${1:-}")
  other_script=$(rest_compile_other_install_script "${1:-}")

  mkdir -p "${target_dir}"
  cp "${source_dir}/${script}" "${target_dir}/${script}"
  cp "${source_dir}/readme.md" "${target_dir}/readme.md"
  rm -f "${target_dir}/${other_script}"
}

# setup.sh --refresh-rest-setup: rewrites db/_setup/rest_compile/ from the
# submodule for the mode in REST_USES_OAUTH (apply.env or the environment),
# so it also picks up a later change of mode.
function refresh_rest_setup() {
  if [[ ! -f ./build.env ]]; then
    echo_error "No dbFlow project here (build.env is missing). Run .dbFlow/setup.sh --refresh-rest-setup in the project root"
    exit 1
  fi

  copy_rest_compile_setup_files "${REST_USES_OAUTH:-TRUE}"
  local script
  script=$(rest_compile_install_script)
  echo_success "Refreshed ${targetpath}/rest_compile/ from the dbFlow submodule: ${script} (rest_compile $(rest_compile_c_version_of "${targetpath}/rest_compile/${script}")) and readme.md"
  print_rest_manual_prepare_hint
}

function print_rest_manual_prepare_hint() {
  local script
  script=$(rest_compile_install_script "${1:-}")
  printf "${BORANGE}REST target preparation required:${NC}\n"
  printf "  Manually install ${CYAN}db/_setup/rest_compile/${script}${NC} in the target system.\n"
  printf "  Additional information can be found in ${CYAN}db/_setup/rest_compile/readme.md${NC}.\n"
}

function install() {
  local yes=${1:-"NO"}
  local install_conn_mode

  install_conn_mode=$(normalize_conn_mode "${CONN_MODE:-SQLNET}")

  if [[ ! -d "${targetpath}" ]]; then
     echo_error "Project setup folder does not exist, so nothing to install. Run \"$0 --generate <project>\" at first!"
     exit 1
  fi

  if [[ ${install_conn_mode} == "REST" ]]; then
    print_rest_manual_prepare_hint
    echo_error "setup.sh --install only supports CONN_MODE=SQLNET"
    exit 1
  fi

  if [[ $yes == "YES" ]]; then
    echo_warning "Force option detected!"
  fi

  ask4admin_user

  if [[ $(toLowerCase "${DB_ADMIN_USER}") != "sys" ]]; then
   DBA_OPTION=""
  fi

  if [[ -z "$DB_ADMIN_PWD" ]]; then
    ask4pwd "Enter password für user ${DB_ADMIN_USER}: " DB_ADMIN_PWD
    DB_ADMIN_PWD="${pass}"
  fi

  if [[ -z "$DB_APP_PWD" ]]; then
    ask4pwd "Enter password für user ${DB_APP_USER}: " DB_APP_PWD
    DB_APP_PWD="${pass}"
  fi

  # validate connection and exit when not working
  check_admin_connection

  PROJECT_INSTALLED=$(is_any_schema_installed)
  WORKSPACE_INSTALLED=$(is_workspace_installed)

  if ([[ "${PROJECT_INSTALLED}" == *"true"* ]] || [[ "${WORKSPACE_INSTALLED}" == *"true"* ]]) && [[ ${yes} == "NO" ]]; then
    [[ "${PROJECT_INSTALLED}" == *"true"* ]] && printf "${BORANGE}One or more schemas exist${NC}\n"
    [[ "${WORKSPACE_INSTALLED}" == *"true"* ]] && printf "${BORANGE}Workspace exists${NC}\n"
    echo_error "Use option -f to force overwrite or schemas and or workspace (drop + create)"

    exit 1
  fi

  print2envsql
  #-----------------------------------------------------------#

  # check every path in given order
  for path in "${array[@]}"
  do
    level1_dir=$targetpath/$path
    if [[ -d "${level1_dir}" ]]; then
      echo "Installing $path"
      for file in $(ls "${level1_dir}" | sort )
      do
        if [[ -f "${level1_dir}"/${file} ]]; then
          BASEFL=$(basename -- "${file}")
          EXTENSION="${BASEFL##*.}"

          if [[ $EXTENSION == "sql" ]]; then
            cd "${level1_dir}" || exit
            echo "Calling ${level1_dir}/${file}"
            exit | ${SQLCLI} -S -L "${DB_ADMIN_USER}/${DB_ADMIN_PWD}@${DB_TNS}${DBA_OPTION}" @"${file}"
            cd ../../..
          elif [[ $EXTENSION == "sh" ]]; then
            cd "${level1_dir}" || exit
            echo "Executing ${level1_dir}/${file}"
            "./${file}" "${yes}" "${DB_ADMIN_PWD}"
            cd ../../..
          fi

        elif [[ -d "${level1_dir}"/${file} ]]; then

          level2_dir=${level1_dir}/${file}

          echo "Installing $file"
          for file2 in $(ls "${level2_dir}" | sort )
          do
            if [[ -f "${level2_dir}"/${file2} ]]; then
              BASEFL=$(basename -- "${file2}")
              EXTENSION="${BASEFL##*.}"

              if [[ $EXTENSION == "sql" ]]; then
                cd "${level2_dir}" || exit
                echo "Calling ${level2_dir}/${file2}"
                exit | ${SQLCLI} -S -L "${DB_ADMIN_USER}/${DB_ADMIN_PWD}@${DB_TNS}${DBA_OPTION}" @"${file2}"
                cd ../../../..
              elif [[ $EXTENSION == "sh" ]]; then
                cd "${level2_dir}" || exit
                echo "Executing ${level2_dir}/${file2}"
                "./${file2}" "${yes}" "${DB_ADMIN_PWD}"
                cd ../../../..
              fi
            fi

          done #file


        fi

      done #file
    fi
  done #path

  #-----------------------------------------------------------#

  remove2envsql

  echo_success "Installation done"

} # install

function copytopath() {
  local target_path=${1}

  if [[ ! -d "${targetpath}" ]]; then
     echo_error "Project setup folder does not exist, so nothing to copy. Run \"$0 --generate <project>\" at first!"
     exit 1
  fi

  [[ -d "${target_path}/${targetpath}" ]] || mkdir -p "${target_path}/db"
  echo "copy ${targetpath} to ${target_path}"
  cp -r ./${targetpath} "${target_path}"/db

  chmod +x "${target_path}"/db/_setup/features/*.sh 2>/dev/null || echo "no files to grant access to"

  echo "copy env files to ${target_path}"
  cp ./build.env "${target_path}"
  cp ./apply.env "${target_path}"

  echo "initialize git and add dbFlow as submodule"
  cp .gitignore "${target_path}"
  cd "${target_path}" || exit
  git init
  git submodule add https://github.com/MaikMichel/dbFlow.git .dbFlow
  ls -la
  cd "${basepath}" || exit

  echo "After changing your database connection you just have to execute:"
  if [[ $(normalize_conn_mode "${CONN_MODE:-SQLNET}") == "SQLNET" ]]; then
    printf "${YELLOW}.dbFlow/setup.sh --install${NC}\n"
    echo "to install your base dependencies"
  else
    echo ".dbFlow/setup.sh --install is only available with CONN_MODE=SQLNET"
  fi
}

# Agent skills (GLOSSARY.md: Agent skill, Routing block), issue #61.
# setup.sh --agents [claude,codex] copies every skill from
# .dbFlow/docs/agents/skills/ to the chosen targets and writes the routing
# block into the target's instructions file:
#   claude -> .claude/skills/<name>/, CLAUDE.md
#   codex  -> .agents/skills/<name>/, AGENTS.md
# Without a value it asks; in CI mode it takes both.

# agent_targets_from <value>: prints the targets of a --agents value, one per
# line in the order claude, codex, or fails on an unknown one
function agent_targets_from() {
  local value=${1// /} target claude="NO" codex="NO"
  local -a targets=()

  IFS=',' read -r -a targets <<< "${value}"
  if [[ ${#targets[@]} -eq 0 ]]; then
    echo_error "--agents needs claude, codex or claude,codex" >&2
    return 1
  fi
  for target in "${targets[@]}"; do
    case "$(toLowerCase "${target}")" in
      claude) claude="YES" ;;
      codex)  codex="YES" ;;
      *)
        echo_error "Unknown agent target '${target}': use claude, codex or claude,codex" >&2
        return 1
        ;;
    esac
  done
  [[ ${claude} == "NO" ]] || echo "claude"
  [[ ${codex} == "NO" ]] || echo "codex"
}

# ask4agent_targets: asks which targets to install to, prints the value
function ask4agent_targets() {
  local choice
  {
    printf "Install the dbFlow agent skills for:\n"
    printf "  1) Claude Code               (.claude/skills/, CLAUDE.md)\n"
    printf "  2) Codex / AGENTS.md agents  (.agents/skills/, AGENTS.md)\n"
    printf "  3) both\n"
  } >&2
  read -r -p "Choice [3]: " choice
  case "${choice:-3}" in
    1) echo "claude" ;;
    2) echo "codex" ;;
    3) echo "claude,codex" ;;
    *) echo_error "Unknown choice '${choice}'" >&2; return 1 ;;
  esac
}

# install_agent_skills <dir>: replaces every skill in <dir> by a fresh copy
function install_agent_skills() {
  local dir=$1 skill_dir name

  mkdir -p "${dir}"
  for skill_dir in "${DBFLOW_AGENT_SKILLS_SOURCE}"/*/; do
    name=$(basename "${skill_dir}")
    rm -rf "${dir:?}/${name}"
    cp -R "${skill_dir%/}" "${dir}/${name}"
  done
  echo_success "Installed dbFlow agent skills to ${dir}/"
}

# write_routing_block <file>: creates or updates the routing block in <file>.
# A block from an earlier dbFlow is replaced in place. Writes through a
# symlink, so CLAUDE.md -> AGENTS.md stays a link.
function write_routing_block() {
  local file=$1 block_file new_file

  block_file=$(mktemp)
  {
    printf "%s\n" "${DBFLOW_ROUTING_START}"
    cat "${DBFLOW_ROUTING_BLOCK}"
    printf "%s\n" "${DBFLOW_ROUTING_END}"
  } > "${block_file}"

  if [[ ! -e "${file}" ]]; then
    cat "${block_file}" > "${file}"
    rm -f "${block_file}"
    echo_success "Created ${file} with the dbFlow routing block"
    return 0
  fi

  new_file=$(mktemp)
  awk \
    -v start="${DBFLOW_ROUTING_START}" \
    -v end="${DBFLOW_ROUTING_END}" \
    -v old_start="${DBFLOW_AGENTS_OLD_START}" \
    -v old_end="${DBFLOW_AGENTS_OLD_END}" \
    -v block_file="${block_file}" \
    '
      function print_block() {
        while ((getline line < block_file) > 0) {
          print line
        }
        close(block_file)
      }
      BEGIN {
        in_block = 0
        replaced = 0
      }
      $0 == start || $0 == old_start {
        if (replaced == 0) {
          print_block()
          replaced = 1
        }
        in_block = 1
        next
      }
      $0 == end || $0 == old_end {
        in_block = 0
        next
      }
      in_block == 0 {
        print
      }
      END {
        if (replaced == 0) {
          if (NR > 0) {
            print ""
          }
          print_block()
        }
      }
    ' "${file}" > "${new_file}" && cat "${new_file}" > "${file}"

  rm -f "${block_file}" "${new_file}"
  echo_success "Updated ${file} with the dbFlow routing block"
}

# manage_agents <value>: installs the skills and routing block for the targets
# in <value> (claude, codex, claude,codex); asks when <value> is empty
function manage_agents() {
  local value=$1 target targets file done_file skip skill_dirs written=()

  if [[ ! -d "${DBFLOW_AGENT_SKILLS_SOURCE}" ]] || [[ ! -f "${DBFLOW_ROUTING_BLOCK}" ]]; then
    echo_error "Missing agent skills in ${DBFLOW_AGENT_SKILLS_SOURCE} or ${DBFLOW_ROUTING_BLOCK}"
    exit 1
  fi
  skill_dirs=( "${DBFLOW_AGENT_SKILLS_SOURCE}"/*/ )
  # without nullglob, an empty folder leaves the pattern itself
  if [[ ${#skill_dirs[@]} -eq 0 || ! -d "${skill_dirs[0]}" ]]; then
    echo_error "No agent skills in ${DBFLOW_AGENT_SKILLS_SOURCE}: update the dbFlow submodule"
    exit 1
  fi

  if [[ -z "${value}" ]]; then
    if is_ci_mode; then
      value="claude,codex"
    else
      value=$(ask4agent_targets) || exit 1
    fi
  fi
  targets=$(agent_targets_from "${value}") || exit 1

  for target in ${targets}; do
    install_agent_skills "$(agent_target_skill_dir "${target}")"
  done

  # the routing block, once per file, also when one is a link to the other
  for target in ${targets}; do
    file=$(agent_target_routing_file "${target}")
    skip="NO"
    for done_file in "${written[@]+"${written[@]}"}"; do
      if [[ "${file}" -ef "${done_file}" ]]; then
        skip="YES"
      fi
    done
    if [[ ${skip} == "NO" ]]; then
      write_routing_block "${file}"
      written+=( "${file}" )
    fi
  done
}


# wizard_ask4pwd <prompt>
# The wizard's password questions are optional: blank means "asked for later".
# In CI mode no one can answer, so they take that default without reading.
function wizard_ask4pwd() {
  if is_ci_mode; then
    pass=""
  else
    ask4pwd "$1"
  fi
}

function wizard() {
  wiz_project_name="${1}"
  env_only=${2}
  apply_only=${3}

  if [[ ${env_only} == "NO" ]]; then
    if [[ ${apply_only} == "NO" ]]; then
      printf "Generate Project: ${BWHITE}${wiz_project_name}${NC}\n"
    else
      printf "Generate ${BGRAY}apply.env${NC} of Project: ${BWHITE}${wiz_project_name}${NC}\n"
    fi
  else
    printf "Configure Project: ${BWHITE}${wiz_project_name}${NC} (${BGRAY}Environment only option${NC})\n"
  fi

  local local_conn_mode
  local_conn_mode=$(normalize_conn_mode "${CONN_MODE:-SQLNET}")
  read -r -p "$(printf "Which connection mode should be used? ${BUNLINE}SQLNET${NC} or ${BUNLINE}REST${NC} [${BGRAY}${local_conn_mode}${NC}]: ")" wiz_conn_mode
  wiz_conn_mode=$(normalize_conn_mode "${wiz_conn_mode:-${local_conn_mode}}")

  if [[ -z ${wiz_conn_mode} ]]; then
    echo_error "CONN_MODE must be SQLNET or REST"
    exit 1
  fi

  if [[ ${apply_only} == "NO" ]]; then
    if [[ ${wiz_conn_mode} == "REST" ]]; then
      wiz_project_mode="S"
      printf "Project mode is fixed to ${BWHITE}SINGLE${NC} because ${BWHITE}CONN_MODE=REST${NC}\n"
    else
      local local_project_mode=${PROJECT_MODE-"M"}
      read -r -p "$(printf "Which dbFlow project mode do you want to use? ${BUNLINE}S${NC}ingle, ${BUNLINE}M${NC}ulti or ${BUNLINE}F${NC}lex [${BGRAY}${local_project_mode:0:1}${NC}]: ")" wiz_project_mode
      wiz_project_mode=${wiz_project_mode:-"${local_project_mode:0:1}"}
    fi

    local local_build_branch=${BUILD_BRANCH-"build"}
    read -r -p "$(printf "When running release tests, what is your prefered branch name [${BGRAY}${local_build_branch}${NC}]: ")" wiz_build_branch
    wiz_build_branch=${wiz_build_branch:-"${local_build_branch}"}

    if [[ -z ${CHANGELOG_SCHEMA} ]]; then
      local_gen_chlog_yn="N"
    else
      local_gen_chlog_yn="Y"
    fi
    read -r -p "$(printf "Would you like to process changelogs during deployment [${BGRAY}${local_gen_chlog_yn}${NC}]: ")" wiz_create_changelogs
    wiz_create_changelogs=${wiz_create_changelogs:-"${local_gen_chlog_yn}"}

    if [[ $(toLowerCase "${wiz_create_changelogs:-${local_gen_chlog_yn}}") == "y" ]]; then
      if [[ $(toLowerCase "${wiz_project_mode}") == "s" ]]; then
        # when SINGLE then there is only one possibility
        wiz_chl_schema=$(default_changelog_schema "${wiz_project_mode}" "${wiz_project_name}")
      elif [[ $(toLowerCase "${wiz_project_mode}") == "f" ]]; then
        local_default_chlog_schema=${CHANGELOG_SCHEMA:-$(default_changelog_schema "${wiz_project_mode}" "${wiz_project_name}")}
        read -r -p "$(printf "What is the schema name the changelog is processed with [${BGRAY}${local_default_chlog_schema}${NC}]: ")" wiz_chl_schema
        wiz_chl_schema=${wiz_chl_schema:-"${local_default_chlog_schema}"}
      elif [[ $(toLowerCase "${wiz_project_mode}") == "m" ]]; then
        local_default_chlog_schema=${CHANGELOG_SCHEMA:-$(default_changelog_schema "${wiz_project_mode}" "${wiz_project_name}")}
        read -r -p "$(printf "What is the schema the changelog is processed with (${BUNLINE}${wiz_project_name}_data${NC}, ${BUNLINE}${wiz_project_name}_logic${NC}, ${BUNLINE}${wiz_project_name}_app${NC}) [${BGRAY}${local_default_chlog_schema}${NC}]: ")" wiz_chl_schema
        wiz_chl_schema=${wiz_chl_schema:-"${local_default_chlog_schema}"}
      fi
    fi
  fi

  if [[ ${wiz_conn_mode} == "SQLNET" ]]; then
    local local_db_tns=${DB_TNS-"localhost:1521/freepdb1"}
    read -r -p "$(printf "Enter database connections [${BGRAY}${local_db_tns}${NC}]: ")" wiz_db_tns
    wiz_db_tns=${wiz_db_tns:-"${local_db_tns}"}

    local local_db_admin_user=${DB_ADMIN_USER-"sys"}
    read -r -p "$(printf "Enter username of admin user (${BUNLINE}admin${NC}, ${BUNLINE}sys${NC}, ...) [${BGRAY}${local_db_admin_user}${NC}]: ")" wiz_db_admin_user
    wiz_db_admin_user=${wiz_db_admin_user:-"${local_db_admin_user}"}

    wizard_ask4pwd "$(printf "Enter password for ${BUNLINE}${wiz_db_admin_user}${NC} [${BGRAY}$(password_hint DB_ADMIN_PWD DB_ADMIN_USER "${wiz_db_admin_user}")${NC}]: ")"
    if [[ ${pass} != "" ]]; then
      wiz_db_admin_pwd=`echo "${pass}"`
    fi

    if [[ $(toLowerCase "${wiz_project_mode}") != "s" ]]; then
      wiz_db_app_user=${DB_APP_USER-"${wiz_project_name}_depl"}
      wizard_ask4pwd "$(printf "Enter password for deployment_user (proxyuser: ${BUNLINE}${wiz_db_app_user}${NC}) [${BGRAY}$(password_hint DB_APP_PWD DB_APP_USER "${wiz_db_app_user}")${NC}]: ")"
    else
      wiz_db_app_user=${DB_APP_USER-"${wiz_project_name}"}
      wizard_ask4pwd "$(printf "Enter password for user ${BUNLINE}${wiz_db_app_user}${NC} [${BGRAY}$(password_hint DB_APP_PWD DB_APP_USER "${wiz_db_app_user}")${NC}]: ")"
    fi
    if [[ ${pass} != "" ]]; then
      wiz_db_app_pwd=`echo "${pass}"`
    fi
  else
    if [[ ${apply_only} == "YES" ]]; then
      ensure_rest_single_mode "${PROJECT_MODE}"
    else
      ensure_rest_single_mode "${wiz_project_mode}"
    fi

    local local_rest_workspace=${REST_WORKSPACE:-${WORKSPACE:-${wiz_project_name}}}
    read -r -p "$(printf "Enter REST target workspace [${BGRAY}${local_rest_workspace}${NC}]: ")" wiz_rest_workspace
    wiz_rest_workspace=${wiz_rest_workspace:-"${local_rest_workspace}"}

    local local_rest_app_schema=${REST_APP_SCHEMA:-${APP_SCHEMA:-${wiz_project_name}}}
    read -r -p "$(printf "Enter REST target app schema [${BGRAY}${local_rest_app_schema}${NC}]: ")" wiz_rest_app_schema
    wiz_rest_app_schema=${wiz_rest_app_schema:-"${local_rest_app_schema}"}

    local local_rest_ords_base local_rest_ords_alias
    local_rest_ords_base=$(resolve_rest_ords_base_default)
    local_rest_ords_alias=$(resolve_rest_ords_alias_default "${wiz_rest_app_schema}")

    read -r -p "$(printf "Enter ORDS base URL: scheme, host and context root (example: https://oracleapex.com/ords) [${BGRAY}${local_rest_ords_base}${NC}]: ")" wiz_rest_ords_base
    wiz_rest_ords_base=${wiz_rest_ords_base:-"${local_rest_ords_base}"}
    wiz_rest_ords_base=$(rem_trailing_slash "${wiz_rest_ords_base}")

    read -r -p "$(printf "Enter ORDS alias, the path segment after the base in the URLs printed by the install script (example: ${BUNLINE}myalias${NC} in https://oracleapex.com/ords/${BUNLINE}myalias${NC}/dbflow/deploy) [${BGRAY}${local_rest_ords_alias}${NC}]: ")" wiz_rest_ords_alias
    wiz_rest_ords_alias=${wiz_rest_ords_alias:-"${local_rest_ords_alias}"}
    wiz_rest_ords_alias=$(rem_trailing_slash "${wiz_rest_ords_alias#/}")

    if [[ -n ${wiz_rest_ords_base} ]] && [[ -n ${wiz_rest_ords_alias} ]]; then
      wiz_rest_sql_url="${wiz_rest_ords_base}/${wiz_rest_ords_alias}${rest_sql_url_path}"
      wiz_rest_oauth_token_url="${wiz_rest_ords_base}/${wiz_rest_ords_alias}${rest_oauth_token_url_path}"
    else
      wiz_rest_sql_url=""
      wiz_rest_oauth_token_url=""
    fi

    # a secret: the question never shows the stored value (#134)
    local local_rest_oauth_basic_b64=${REST_OAUTH_BASIC_B64-""} local_rest_oauth_basic_b64_hint=""
    [[ -n ${local_rest_oauth_basic_b64} ]] && local_rest_oauth_basic_b64_hint="leave blank to keep the stored value"
    read -r -p "$(printf "Enter REST OAuth Basic B64 value [${BGRAY}${local_rest_oauth_basic_b64_hint}${NC}]: ")" wiz_rest_oauth_basic_b64
    wiz_rest_oauth_basic_b64=${wiz_rest_oauth_basic_b64:-"${local_rest_oauth_basic_b64}"}

    local local_rest_uses_oauth=${REST_USES_OAUTH:-"TRUE"}
    read -r -p "$(printf "Use OAuth for REST authentication? (TRUE/FALSE) [${BGRAY}${local_rest_uses_oauth}${NC}]: ")" wiz_rest_uses_oauth
    wiz_rest_uses_oauth=${wiz_rest_uses_oauth:-"${local_rest_uses_oauth}"}
    if rest_uses_oauth "${wiz_rest_uses_oauth}"; then wiz_rest_uses_oauth="TRUE"; else wiz_rest_uses_oauth="FALSE"; fi
  fi

  local wiz_app_id_map_default
  if [[ ${wiz_conn_mode} == "SQLNET" ]]; then
    echo_warning "When APP_ID_MAP is set, APP_OFFSET is ignored; mapped target IDs are used directly."
  fi
  wiz_app_id_map_default=$(resolve_app_id_map_default)
  if [[ -n ${wiz_app_id_map_default} ]]; then
    read -r -p "$(printf "Enter app id mapping source:target [,source:target] [${BGRAY}${wiz_app_id_map_default}${NC}]: ")" wiz_app_id_map
    wiz_app_id_map=${wiz_app_id_map:-"${wiz_app_id_map_default}"}
  else
    read -r -p "$(printf "Enter app id mapping source:target [,source:target] [${BGRAY}leave blank to write example comment${NC}]: ")" wiz_app_id_map
    wiz_app_id_map=${wiz_app_id_map:-""}
  fi

  local local_depot_path=${DEPOT_PATH-"_depot"}
  read -r -p "$(printf "Enter path to depot [${BGRAY}${local_depot_path}${NC}]: ")" wiz_depot_path
  wiz_depot_path=${wiz_depot_path:-"${local_depot_path}"}

  local local_stage=${STAGE-"develop"}
  read -r -p "$(printf "Enter stage of this configuration mapped to branch (${BUNLINE}develop${NC}, ${BUNLINE}test${NC}, ${BUNLINE}master${NC}) [${BGRAY}${local_stage}${NC}]: ")" wiz_stage
  wiz_stage=${wiz_stage:-"${local_stage}"}

  local local_sqlcli=${SQLCLI-"sqlplus"}
  read -r -p "$(printf "Install with ${BUNLINE}sql(cl)${NC} or ${BUNLINE}sqlplus${NC}? [${BGRAY}${local_sqlcli}${NC}]: ")" wiz_sqlcli
  wiz_sqlcli=${wiz_sqlcli:-"${local_sqlcli}"}

  local local_logpath=${LOG_PATH-"_logs"}
  read -r -p "$(printf "Enter path to place logfiles and artifacts into after installation? [${BGRAY}${local_logpath}${NC}]: ")" wiz_logpath
  wiz_logpath=${wiz_logpath:-"${local_logpath}"}

  local local_clear_schema_on_init=${CLEAR_SCHEMA_ON_INIT-"NO"}
  read -r -p "$(printf "Clear target schema on init deployment? [${BGRAY}${local_clear_schema_on_init}${NC}]: ")" wiz_clear_schema_on_init
  wiz_clear_schema_on_init=$(normalize_yes_no "${wiz_clear_schema_on_init:-${local_clear_schema_on_init}}")

  if [[ ${apply_only} == "NO" ]]; then

    if [[ ${env_only} == "NO" ]]; then
      read -r -p "$(printf "Do you wish to generate and install default tooling? (Logger, utPLSQL, teplsql, tapi) [${BGRAY}Y${NC}]: ")" wiz_with_tools
      wiz_with_tools=${wiz_with_tools:-"Y"}

      if [[ $(toLowerCase "${wiz_project_mode}") != "f" ]]; then
        # ask for application IDs
        wiz_apex_ids=""
        read -r -p "Enter application IDs (comma separated) you wish to use initialy (100,101,...): " wiz_apex_ids

        # ask for restful Modulsa
        wiz_rest_modules=""
        read -r -p "Enter restful Moduls (comma separated) you wish to use initialy (api,test,...): " wiz_rest_modules
      fi
    else
      wiz_with_tools="N"
    fi

  fi
}

# require_wiz_vars <name>...
# Exits 1 and names every variable that is not set. An empty value counts as
# set. These wiz_* variables are the public interface for generating a
# project without the wizard (setup.sh -g <name> -w), see docs/setup.md.
function require_wiz_vars() {
  local name missing=()

  for name in "$@"; do
    [[ -n ${!name+x} ]] || missing+=( "${name}" )
  done

  if [[ ${#missing[@]} -gt 0 ]]; then
    echo_error "Not all vars set, missing: $(join_by ", " "${missing[@]}")"
    exit 1
  fi
}

# check_apply_wiz_vars <conn_mode> <project_mode>
# Validates the modes and the wiz_* variables apply.env is written from.
# The modes as normalize_conn_mode and normalize_project_mode print them:
# empty means unknown. Sets the default of wiz_clear_schema_on_init and
# turns wiz_sqlcli=sqlcl into sql.
function check_apply_wiz_vars() {
  local conn_mode=$1
  local project_mode=$2

  if [[ -z ${conn_mode} ]]; then
    echo_error "unknown connection mode, use SQLNET or REST"
    exit 1
  fi

  if [[ -z ${project_mode} ]]; then
    echo_error "unknown or empty project mode, use S(INGLE), M(ULTI) or F(LEX)"
    exit 1
  fi

  require_wiz_vars wiz_depot_path wiz_stage wiz_sqlcli wiz_logpath
  wiz_sqlcli=$(normalize_sqlcli "${wiz_sqlcli}")
  # dbFlux 5.7.1 does not send it, and schema clearing is opt-in
  wiz_clear_schema_on_init=${wiz_clear_schema_on_init:-${CLEAR_SCHEMA_ON_INIT:-NO}}

  if [[ ${conn_mode} == "REST" ]]; then
    ensure_rest_single_mode "${project_mode}" "${conn_mode}"
    require_wiz_vars wiz_rest_sql_url wiz_rest_app_schema wiz_rest_workspace \
                     wiz_rest_oauth_token_url wiz_rest_oauth_basic_b64
  else
    require_wiz_vars wiz_db_tns wiz_db_app_user wiz_db_admin_user
  fi
}

# The variables write_apply writes itself, in either connection mode. Any other
# assignment in the previous apply.env is kept, see kept_apply_lines.
APPLY_ENV_NAMES=" CONN_MODE APP_ID_MAP REST_SQL_URL REST_APP_SCHEMA REST_WORKSPACE \
REST_OAUTH_TOKEN_URL REST_OAUTH_BASIC_B64 REST_USES_OAUTH REST_PROXY REST_CLIENT_TOKEN \
DB_TNS DB_APP_USER DB_APP_PWD DB_ADMIN_USER DB_ADMIN_PWD DEPOT_PATH STAGE APP_OFFSET \
SQLCLI CLEAR_SCHEMA_ON_INIT TEAMS_WEBHOOK_URL LOG_PATH VAR_LIST "

# Variables older dbFlow versions wrote to apply.env and nothing reads any
# more. They are dropped, not kept as the user's own.
RETIRED_APPLY_ENV_NAMES=" REST_APP_ID_MAP DO_NOT_CLEAR_SCHEMA_ON_INIT DB_PASSWORD DB_ADMINUSER USE_PROXY APEX_USER "

# env_assignment <name> <value>
# Prints name=value, the value in double quotes when it holds anything but
# plain characters, so that sourcing apply.env gives the value back.
function env_assignment() {
  local name=$1 value=$2

  if [[ ${value} =~ ^[A-Za-z0-9_./:,@%+=-]*$ ]]; then
    echo "${name}=${value}"
  else
    value=${value//\\/\\\\}
    value=${value//\"/\\\"}
    value=${value//\$/\\\$}
    value=${value//\`/\\\`}
    echo "${name}=\"${value}\""
  fi
}

# previous_apply_value <name> [<file>]
# Prints the value <name> has in the previous apply.env (default ./apply.env),
# without the environment overrides: the file is sourced in a subshell.
function previous_apply_value() {
  local name=$1 file=${2:-./apply.env}

  [[ -f ${file} ]] || return 0
  (
    set +o errexit +o errtrace
    unset "${name}"
    # shellcheck source=/dev/null
    source "${file}" >/dev/null 2>&1
    printf '%s' "${!name-}"
  )
}

# stored_secret_line <name> [<file>]
# Prints, exactly as it is, the last line of the previous apply.env (default
# ./apply.env) that assigns <name> a value that is not empty. Prints nothing
# when there is none. The line is copied, not built from the sourced value:
# a value that refers to a variable (DB_APP_PWD=${CI_SECRET}) stays a
# reference, so a secret from the environment is never written to apply.env
# (docs/adr/0002). The file has passed check_env_file (docs/adr/0008), so the
# line is a complete top-level assignment.
function stored_secret_line() {
  local name=$1 file=${2:-./apply.env} line found="" value

  [[ -f ${file} ]] || return 0
  while IFS= read -r line || [[ -n ${line} ]]; do
    [[ ${line} =~ ${ENV_FILE_ASSIGN} ]] || continue
    [[ ${BASH_REMATCH[2]} == "${name}" ]] && found=${line}
  done < "${file}"
  [[ -n ${found} ]] || return 0

  value=${found#*=}
  [[ ${value} =~ ^(\"\"|\'\')?([[:space:]]+#.*)?[[:space:]]*$ ]] && return 0
  echo "${found}"
}

# stored_password_line <pwd_name> <user_name> <user> [<file>]
# Prints the stored password line of <pwd_name> (see stored_secret_line), still
# encoded, when <user_name> in the previous apply.env is <user> (ignoring
# case, like Oracle does for unquoted names). Prints nothing otherwise: the
# password belongs to another user or there is none.
function stored_password_line() {
  local pwd_name=$1 user_name=$2 user=$3 file=${4:-./apply.env}
  local line previous_user

  line=$(stored_secret_line "${pwd_name}" "${file}")
  [[ -n ${line} ]] || return 0
  previous_user=$(previous_apply_value "${user_name}" "${file}")
  [[ $(toLowerCase "${previous_user}") == $(toLowerCase "${user}") ]] || return 0

  echo "${line}"
}

# password_hint <pwd_name> <user_name> <user>
# The hint of the wizard's password question for <user>.
function password_hint() {
  if [[ -n $(stored_password_line "$1" "$2" "$3") ]]; then
    echo "leave blank to keep the stored password"
  else
    echo "leave blank and you will be asked for"
  fi
}

# write_password <pwd_name> <user_name> <user> <new_password>
# Prints the line of <pwd_name>: the new password encoded when one is given,
# else the stored password of <user>, else an empty assignment.
function write_password() {
  local pwd_name=$1 user_name=$2 user=$3 new_pwd=$4 line

  if [[ -n ${new_pwd} ]]; then
    echo "${pwd_name}=\"!$(encode_pwd "${new_pwd}")\""
    return 0
  fi

  line=$(stored_password_line "${pwd_name}" "${user_name}" "${user}")
  echo "${line:-${pwd_name}=}"
}

# kept_apply_lines [<file>]
# Prints, exactly as they are, the lines of the previous apply.env (default
# ./apply.env) that assign a variable write_apply does not write itself, such
# as the variables VAR_LIST hands to the hooks. Comments are left out. The file
# has passed check_env_file in source_apply_env (docs/adr/0008), so every
# assignment is complete on its own line.
function kept_apply_lines() {
  local file=${1:-./apply.env} line

  [[ -f ${file} ]] || return 0
  while IFS= read -r line || [[ -n ${line} ]]; do
    [[ ${line} =~ ${ENV_FILE_ASSIGN} ]] || continue
    [[ ${APPLY_ENV_NAMES} == *" ${BASH_REMATCH[2]} "* ]] && continue
    [[ ${RETIRED_APPLY_ENV_NAMES} == *" ${BASH_REMATCH[2]} "* ]] && continue
    echo "${line}"
  done < "${file}"
}

# write_apply [<conn_mode>]
# Without an argument (setup.sh -a) the modes are resolved and validated here.
# generate passes the connection mode it has already validated.
# Values the wizard does not ask for (APP_OFFSET, REST_PROXY, TEAMS_WEBHOOK_URL,
# VAR_LIST) keep their loaded value, from the previous apply.env or the
# environment; the user's own variables are kept as well. REST_CLIENT_TOKEN is
# a secret: it comes from wiz_rest_client_token or the previous apply.env only.
function write_apply() {
  local effective_conn_mode=${1:-}
  local effective_app_id_map kept_lines client_token_line app_pwd_line admin_pwd_line

  if [[ -z ${effective_conn_mode} ]]; then
    effective_conn_mode=$(normalize_conn_mode "${wiz_conn_mode:-${CONN_MODE:-SQLNET}}")
    check_apply_wiz_vars "${effective_conn_mode}" "$(normalize_project_mode "${wiz_project_mode:-${PROJECT_MODE:-SINGLE}}")"
  fi
  effective_app_id_map=${wiz_app_id_map:-$(resolve_app_id_map_default)}
  # read before apply.env is overwritten
  kept_lines=$(kept_apply_lines ./apply.env)
  # a secret: the given one, else the one from the previous apply.env, never
  # one from the environment (docs/adr/0002)
  if [[ -n ${wiz_rest_client_token:-} ]]; then
    client_token_line=$(env_assignment REST_CLIENT_TOKEN "${wiz_rest_client_token}")
  else
    client_token_line=$(stored_secret_line REST_CLIENT_TOKEN ./apply.env)
  fi
  app_pwd_line=$(write_password DB_APP_PWD DB_APP_USER "${wiz_db_app_user:-}" "${wiz_db_app_pwd:-}")
  admin_pwd_line=$(write_password DB_ADMIN_PWD DB_ADMIN_USER "${wiz_db_admin_user:-}" "${wiz_db_admin_pwd:-}")

  # apply.env holds secrets: only the owner may read it (mode 600), also
  # when it already exists with another mode
  ( umask 077; touch apply.env ) && chmod 600 apply.env

  # apply.env
  {
    echo "# Connection Mode"
    echo "CONN_MODE=${effective_conn_mode}"
    echo ""
    if [[ ${effective_conn_mode} == "SQLNET" ]] && [[ -n ${effective_app_id_map} ]]; then
      echo "# APP_ID_MAP uses exact target IDs and overrides APP_OFFSET."
    fi
    if [[ -n ${effective_app_id_map} ]]; then
      echo "APP_ID_MAP=\"${effective_app_id_map}\""
    else
      echo "# APP_ID_MAP=\"$(get_app_id_map_example)\""
    fi
    echo ""

    if [[ ${effective_conn_mode} == "REST" ]]; then
      echo "# REST Connection"
      echo "REST_SQL_URL=${wiz_rest_sql_url}"
      echo "REST_APP_SCHEMA=${wiz_rest_app_schema}"
      echo "REST_WORKSPACE=${wiz_rest_workspace}"
      echo "REST_OAUTH_TOKEN_URL=${wiz_rest_oauth_token_url}"
      echo "REST_OAUTH_BASIC_B64=${wiz_rest_oauth_basic_b64}"
      echo "REST_USES_OAUTH=${wiz_rest_uses_oauth:-TRUE}"
      env_assignment REST_PROXY "${REST_PROXY:-}"
      if [[ -n ${client_token_line} ]]; then
        echo "# client token printed once by the rest_compile install script, a new one: exec rest_compile.rotate_client_token"
        echo "${client_token_line}"
      else
        echo "# REST_CLIENT_TOKEN=  # set to the value printed once by the rest_compile install script (exec rest_compile.rotate_client_token for a new one)"
      fi
      echo ""
    else
      echo "# DB Connection"
      echo "DB_TNS=${wiz_db_tns}"
      echo ""
      echo "# Deployment User"
      echo "DB_APP_USER=${wiz_db_app_user}"
      echo "${app_pwd_line}"
      echo ""
      echo "# SYS/ADMIN Pass"
      echo "DB_ADMIN_USER=${wiz_db_admin_user}"
      echo "${admin_pwd_line}"
      echo ""
    fi

    echo "# Path to Depot"
    echo "DEPOT_PATH=${wiz_depot_path}"
    echo ""
    echo "# Stage mapped to source branch ( develop test master )"
    echo "# this is used to get artifacts from depot_path"
    echo "STAGE=${wiz_stage}"
    echo ""
    echo ""
    echo "# ADD this to original APP-NUM"
    env_assignment APP_OFFSET "${wiz_app_offset:-${APP_OFFSET:-0}}"
    echo ""
    echo "# Scripts are executed with"
    echo "SQLCLI=${wiz_sqlcli}"
    echo ""
    echo "# On init deployments clear target schema(s) only when explicitly enabled"
    echo "CLEAR_SCHEMA_ON_INIT=${wiz_clear_schema_on_init}"
    echo ""
    echo "# TEAMS Channel to Post to on success"
    env_assignment TEAMS_WEBHOOK_URL "${TEAMS_WEBHOOK_URL:-}"
    echo ""
    echo "# Path to pace logs and artifacts into after installation"
    echo "LOG_PATH=${wiz_logpath}"
    echo ""
    echo "# List of Environment Vars to inject into global hooks, separated by colons"
    if [[ -n ${VAR_LIST:-} ]]; then
      env_assignment VAR_LIST "${VAR_LIST}"
    else
      echo "# VAR_LIST=\"LOG_PATH:STAGE:DEPOT_PATH\""
    fi

    if [[ -n ${kept_lines} ]]; then
      echo ""
      echo "# Kept from the previous apply.env"
      echo "${kept_lines}"
    fi

  } > apply.env
}

function generate() {
  local effective_conn_mode effective_project_mode
  effective_conn_mode=$(normalize_conn_mode "${wiz_conn_mode:-${CONN_MODE:-SQLNET}}")

  # validate everything before the first file is written
  require_wiz_vars wiz_project_mode wiz_build_branch wiz_create_changelogs
  effective_project_mode=$(normalize_project_mode "${wiz_project_mode}")
  check_apply_wiz_vars "${effective_conn_mode}" "${effective_project_mode}"
  # S, M or F from here on, whether given as letter or word
  wiz_project_mode=${effective_project_mode:0:1}
  wiz_chl_schema=${wiz_chl_schema:-$(default_changelog_schema "${wiz_project_mode}" "${wiz_project_name}")}
  # SINGLE: the users script is named after DB_APP_USER, not the folder
  local single_users_file="${targetpath}/users/00_create_${wiz_db_app_user:-${wiz_project_name}}.sql"

  printf "${CYAN}Generating project with following options${NC}\n"
  printf "  Project:                          ${BWHITE}${wiz_project_name}${NC}\n"
  printf "  Mode:                             ${BWHITE}${wiz_project_mode}${NC}\n"
  printf "  Connection Mode:                  ${BWHITE}${effective_conn_mode}${NC}\n"
  printf "  Build Branch:                     ${BWHITE}${wiz_build_branch}${NC}\n"
  printf "  Create Changelogs:                ${BWHITE}${wiz_create_changelogs}${NC}\n"
  printf "  Schema Changelog proccessed:      ${BWHITE}${wiz_chl_schema}${NC}\n"
  if [[ ${effective_conn_mode} == "REST" ]]; then
    printf "  REST SQL URL:                     ${BWHITE}${wiz_rest_sql_url}${NC}\n"
    printf "  REST App Schema:                  ${BWHITE}${wiz_rest_app_schema}${NC}\n"
    printf "  REST Workspace:                   ${BWHITE}${wiz_rest_workspace}${NC}\n"
    printf "  REST OAuth URL:                   ${BWHITE}${wiz_rest_oauth_token_url}${NC}\n"
  else
    printf "  Connection:                       ${BWHITE}${wiz_db_tns}${NC}\n"
    printf "  Admin User:                       ${BWHITE}${wiz_db_admin_user}${NC}\n"
    printf "  Deployment User:                  ${BWHITE}${wiz_db_app_user}${NC}\n"
  fi
  printf "  App ID Map:                       ${BWHITE}${wiz_app_id_map:-# $(get_app_id_map_example)}${NC}\n"
  printf "  Location depot:                   ${BWHITE}${wiz_depot_path}${NC}\n"
  printf "  Location logs:                    ${BWHITE}${wiz_logpath}${NC}\n"
  printf "  Branch is mapped to Stage:        ${BWHITE}${wiz_stage}${NC}\n"
  printf "  SQl commandline:                  ${BWHITE}${wiz_sqlcli}${NC}\n"
  printf "  Clear schema on init:              ${BWHITE}${wiz_clear_schema_on_init}${NC}\n"
  printf "  Install default tools:            ${BWHITE}${wiz_with_tools}${NC}\n"
  printf "  Configure with default apps:      ${BWHITE}${wiz_apex_ids}${NC}\n"
  printf "  Configure with default modules:   ${BWHITE}${wiz_rest_modules}${NC}\n"
  printf "  Just install environment onyl:    ${BWHITE}${env_only}${NC}\n"
  echo


  printf "${BGRAY}... working ... ${NC}\n"

  # create directories :: wiz_project_mode
  if [[ ${env_only} == "NO" ]]; then
    if [[ $(toLowerCase "${wiz_project_mode}") == "m" ]]; then
      mkdir -p db/{.hooks/{pre,post},"${wiz_project_name}"_data/{.hooks/{pre,post},sequences,tables/tables_ddl,indexes/{primaries,uniques,defaults},constraints/{primaries,foreigns,checks,uniques},contexts,policies,sources/{types,packages,functions,procedures,triggers},jobs,views,mviews,tests/packages,patch/{private,public},ddl/{init,patch/{pre,post}},dml/{base,init,patch/{pre,post}}}}
      mkdir -p db/{.hooks/{pre,post},"${wiz_project_name}"_logic/{.hooks/{pre,post},sequences,tables/tables_ddl,indexes/{primaries,uniques,defaults},constraints/{primaries,foreigns,checks,uniques},contexts,policies,sources/{types,packages,functions,procedures,triggers},jobs,views,mviews,tests/packages,patch/{private,public},ddl/{init,patch/{pre,post}},dml/{base,init,patch/{pre,post}}}}
      mkdir -p db/{.hooks/{pre,post},"${wiz_project_name}"_app/{.hooks/{pre,post},sequences,tables/tables_ddl,indexes/{primaries,uniques,defaults},constraints/{primaries,foreigns,checks,uniques},contexts,policies,sources/{types,packages,functions,procedures,triggers},jobs,views,mviews,tests/packages,patch/{private,public},ddl/{init,patch/{pre,post}},dml/{base,init,patch/{pre,post}}}}
    elif [[ $(toLowerCase "${wiz_project_mode}") == "s" ]]; then
      mkdir -p db/{.hooks/{pre,post},"${wiz_project_name}"/{.hooks/{pre,post},sequences,tables/tables_ddl,indexes/{primaries,uniques,defaults},constraints/{primaries,foreigns,checks,uniques},contexts,policies,sources/{types,packages,functions,procedures,triggers},jobs,views,mviews,tests/packages,patch/{private,public},ddl/{init,patch/{pre,post}},dml/{base,init,patch/{pre,post}}}}
    elif [[ $(toLowerCase "${wiz_project_mode}") == "f" ]]; then
      mkdir -p db/{.hooks/{pre,post},"${wiz_project_name}"_app/{.hooks/{pre,post},sequences,tables/tables_ddl,indexes/{primaries,uniques,defaults},constraints/{primaries,foreigns,checks,uniques},contexts,policies,sources/{types,packages,functions,procedures,triggers},jobs,views,mviews,tests/packages,patch/{private,public},ddl/{init,patch/{pre,post}},dml/{base,init,patch/{pre,post}}}}
    else
      echo_error "unknown type ${wiz_project_mode}"
      exit 1
    fi
  fi


  # build.env
  {
    echo "# project name"
    echo "PROJECT=${wiz_project_name}"
    echo ""
    echo ""
    if [[ $(toLowerCase "${wiz_project_mode}") == "m" ]]; then
      echo "# In project mode MULTI, we have a classic 3 tier model"
      echo "PROJECT_MODE=MULTI"
      echo "APP_SCHEMA=${wiz_project_name}_app"
      echo "DATA_SCHEMA=${wiz_project_name}_data"
      echo "LOGIC_SCHEMA=${wiz_project_name}_logic"
    elif [[ $(toLowerCase "${wiz_project_mode}") == "s" ]]; then
      echo "# In project mode SINGLE, we have only one schema"
      echo "PROJECT_MODE=SINGLE"
      echo "APP_SCHEMA=${wiz_project_name}"
    elif [[ $(toLowerCase "${wiz_project_mode}") == "f" ]]; then
      echo "# In project mode FLEX, you have to create the schemas on your own"
      echo "# and don't forget to grant connect through proxy_user "
      echo "PROJECT_MODE=FLEX"
    fi
    echo ""

    if [[ $(toLowerCase "${wiz_project_mode}") != "f" ]]; then
      echo ""
      echo "# workspace app belongs to"
      echo "WORKSPACE=${wiz_project_name}"
      echo ""
    fi


    echo ""
    echo "# Name of the branch, where release tests are build"
    echo "BUILD_BRANCH=${wiz_build_branch}"
    echo ""


    echo ""
    echo "# Generate a changelog with these settings"
    echo "# When template.sql file found in reports/changelog then it will be"
    echo "# executed on apply with the CHANGELOG_SCHEMA ."
    echo "# The changelog itself is structured using INTENT_PREFIXES to look"
    echo "# for in commits and to place them in corresponding INTENT_NAMES inside"
    echo "# the file itself. You can define a regexp in TICKET_MATCH to look for"
    echo "# keys to link directly to your ticketsystem using TICKET_URL"


    if [[ $(toLowerCase "${wiz_create_changelogs}") == "y" ]]; then
      echo "CHANGELOG_SCHEMA=${wiz_chl_schema}"
      echo "INTENT_PREFIXES=( Feat Fix )"
      echo "INTENT_NAMES=( Features Fixes )"
      echo "INTENT_ELSE=\"Others\""
      echo "TICKET_MATCH=\"[A-Z]\+-[0-9]\+\""
      echo "TICKET_URL=\"https://url-to-your-issue-tracker-like-jira/browse\""

      if [[ ${env_only} == "NO" ]]; then
        chltemplate=reports/changelog/template.sql
        if [[ ! -f ${chltemplate} ]]; then
          [[ -d reports/changelog ]] || mkdir -p reports/changelog
          cp ".dbFlow/scripts/changelog_template.sql" ${chltemplate}
        fi
      else
        echo "# this was an env-only configuration so you have to"
        echo "# copy template to reports/changelog folder on your own"
        echo "# cp .dbFlow/scripts/changelog_template.sql ${chltemplate}"
      fi
    else
      echo "# copy template to reports/changelog folder"
      echo "# cp .dbFlow/scripts/changelog_template.sql ${chltemplate}"
      echo "# CHANGELOG_SCHEMA=PROCESSING_SCHEMA"
      echo "# INTENT_PREFIXES=( Feat Fix )"
      echo "# INTENT_NAMES=( Features Fixes )"
      echo "# INTENT_ELSE=\"Others\""
      echo "# TICKET_MATCH=\"[A-Z]\+-[0-9]\+\""
      echo "# TICKET_URL=\"https://url-to-your-issue-tracker-like-jira/browse\""
    fi
    echo ""
    echo "# Set a personal reminder, which will ask you to proceed"
    echo "REMIND_ME=\"\""
    echo ""
  } > build.env

  write_apply "${effective_conn_mode}"

  if [[ ${effective_conn_mode} == "REST" ]]; then
    copy_rest_compile_setup_files "${wiz_rest_uses_oauth:-TRUE}"
  fi

  # write gitignore
  [[ -f .gitignore ]] || touch .gitignore
  write_line_if_not_exists "# dbFlow target infos" .gitignore
  write_line_if_not_exists "apply.env" .gitignore

  # debug artefacts (DBFLOW_DEBUG) may hold secrets; .gitignore takes the
  # log path relative to the project, without a leading ./
  local ignored_logpath="${wiz_logpath}"
  while [[ ${ignored_logpath} == "./"* ]]; do ignored_logpath="${ignored_logpath#./}"; done
  if [[ ${ignored_logpath} != "/"* ]] && [[ ${ignored_logpath} != ".."* ]]; then
    write_line_if_not_exists "${ignored_logpath%/}/debug_*" .gitignore
  fi

  echo "" >> .gitignore
  write_line_if_not_exists "# static files" .gitignore
  if [[ $(toLowerCase "${wiz_project_mode}") == "f" ]]; then
    write_line_if_not_exists "static/**/f*/dist" .gitignore
  else
    write_line_if_not_exists "static/f*/dist" .gitignore
  fi

  echo "" >> .gitignore
  write_line_if_not_exists "# vscode configuration" .gitignore
  write_line_if_not_exists ".vscode" .gitignore

  if [[ ${wiz_depot_path} != ".."* ]] || [[ ${wiz_depot_path} != "/"* ]]; then
    echo "" >> .gitignore
    write_line_if_not_exists "# depot inside working dir" .gitignore
    write_line_if_not_exists "${wiz_depot_path}" .gitignore
  fi

  if [[ ${env_only} == "NO" ]]; then
    # create targetpath directory
    mkdir -p "${targetpath}"/{tablespaces,directories,users,features,workspaces/"${wiz_project_name}",acls}
    mkdir -p "${wiz_depot_path}"

    # copy some examples into it
    if [[ $(toLowerCase "${wiz_project_mode}") != "f" ]]; then
      cp -rf .dbFlow/scripts/setup/workspaces/workspace/* "${targetpath}/workspaces/${wiz_project_name}"
      cp -rf .dbFlow/scripts/setup/workspaces/*.* "${targetpath}/workspaces"
    fi
    cp -rf .dbFlow/scripts/setup/acls/* "${targetpath}/acls"

    if [[ $(toLowerCase "${wiz_with_tools}") == "y" ]]; then
      cp -rf .dbFlow/scripts/setup/features/* "${targetpath}/features"
      chmod +x "${targetpath}"/features/*.sh 2>/dev/null || echo "no files to grant access to"
    else
      mkdir -p "${targetpath}"/features
    fi

    # create gen_users..
    if [[ $(toLowerCase "${wiz_project_mode}") == "m" ]]; then
      sed "s/\^wiz_db_app_user/${wiz_project_name}_depl/g" .dbFlow/scripts/setup/users/00_depl.sql > "${targetpath}/users/00_create_${wiz_project_name}_depl.sql"

      sed "s/\^schema_name/${wiz_project_name}_data/g" .dbFlow/scripts/setup/users/01_schema.sql > "${targetpath}/users/01_create_${wiz_project_name}_data.sql"
      sed "s/\^schema_name/${wiz_project_name}_logic/g" .dbFlow/scripts/setup/users/01_schema.sql > "${targetpath}/users/02_create_${wiz_project_name}_logic.sql"
      sed "s/\^schema_name/${wiz_project_name}_app/g" .dbFlow/scripts/setup/users/01_schema.sql > "${targetpath}/users/03_create_${wiz_project_name}_app.sql"

      for schema_file in 01_create_${wiz_project_name}_data.sql \
                         02_create_${wiz_project_name}_logic.sql \
                         03_create_${wiz_project_name}_app.sql; do
        rewrite_file "${targetpath}/users/${schema_file}" "s/\^wiz_db_app_user/${wiz_project_name}_depl/g"
      done

    elif [[ $(toLowerCase "${wiz_project_mode}") == "s" ]]; then
      # SINGLE: the schema folder is only a label, so create and grant
      # DB_APP_USER, never a user named after the folder (see ADR 0007).
      # ^db_app_user is resolved at --install time from env.sql (apply.env).
      cat .dbFlow/scripts/setup/users/00_depl.sql > "${single_users_file}"
      sed "s/\^schema_name/^db_app_user/g" .dbFlow/scripts/setup/users/02_grants.sql >> "${single_users_file}"
    elif [[ $(toLowerCase "${wiz_project_mode}") == "f" ]]; then
      sed "s/\^wiz_db_app_user/${wiz_project_name}_depl/g" .dbFlow/scripts/setup/users/00_depl.sql > "${targetpath}/users/00_create_${wiz_project_name}_depl.sql"
    fi

    # static files
    mkdir -p {apex,static,rest,reports,.hooks/{pre,post}}

    # default directories
    # split ids gen directories
    if [[ $(toLowerCase "${wiz_project_mode}") != "f" ]]; then
      apexids=(`echo "${wiz_apex_ids}" | sed 's/,/\n/g'`)
      for apxID in "${apexids[@]}"
      do
        mkdir -p apex/f"${apxID}"
        mkdir -p static/f"${apxID}"/{dist/{css,img,js},src/{css,img,js}}
      done
    fi


    # default directories
    # split modules
    if [[ $(toLowerCase "${wiz_project_mode}") != "f" ]]; then
      restmodules=(`echo "${wiz_rest_modules}" | sed 's/,/\n/g'`)
      for restMOD in "${restmodules[@]}"
      do
        mkdir -p rest/modules/"${restMOD}"
        mkdir -p rest/access/{privileges,roles,mapping}
      done
    fi

    # workspace files
    if [[ $(toLowerCase "${wiz_project_mode}") != "f" ]]; then
      local ws_app_schema="${wiz_project_name}_app"
      if [[ $(toLowerCase "${wiz_project_mode}") == "s" ]]; then
        # SINGLE: the workspace schema is DB_APP_USER, resolved from env.sql
        ws_app_schema="^db_app_user"
      fi

      # one rewrite per file, so a failure never leaves it half rewritten
      for ws_file in create_00_workspace.sql create_01_user_wsadmin.sql; do
        rewrite_file "${targetpath}/workspaces/${wiz_project_name}/${ws_file}" \
          "s/\^workspace/${wiz_project_name}/g;s/\^app_schema/${ws_app_schema}/g"
      done
    fi
  fi

  show_generate_summary "${wiz_project_name}" "${env_only}"
} # generate

function is_any_schema_installed () {
    # SINGLE: the user that gets dropped and recreated is DB_APP_USER, the
    # schema folder (APP_SCHEMA) is only a label (see ADR 0007)
    local single_user_term=""
    if [[ ${PROJECT_MODE:-} == "SINGLE" && -n ${DB_APP_USER:-} ]]; then
      single_user_term=", upper('${DB_APP_USER}')"
    fi

    ${SQLCLI} -S -L "${DB_ADMIN_USER}/${DB_ADMIN_PWD}@${DB_TNS}${DBA_OPTION}" << EOF
    set heading off
    set feedback off
    set pages 0
    with checksql as (select count(1) cnt
                        from all_users
                       where username in (upper('${DATA_SCHEMA}'), upper('${LOGIC_SCHEMA}'), upper('${APP_SCHEMA}')${single_user_term}))
    select case when nvl(cnt, 0) = 0 then 'false' else 'true' end
      from checksql;

EOF

}

function is_workspace_installed () {
  ${SQLCLI} -S -L "${DB_ADMIN_USER}/${DB_ADMIN_PWD}@${DB_TNS}${DBA_OPTION}" << EOF
    set heading off
    set feedback off
    set pages 0
    with checksql as (select count(1) cnt
                        from apex_workspaces
                       where workspace = upper('${WORKSPACE}'))
    select case when nvl(cnt, 0) = 0 then 'false' else 'true' end
      from checksql;

EOF

}

# check_name <kind> <name>: exits 4 unless <name> is a valid schema name: a
# letter, then letters, digits or _. Names become folder names and go into sed
# replacements (rewrite_file), so /, & or \ must not get through (#98).
function check_name() {
  local kind=$1
  local name=$2

  if [[ ! "${name}" =~ ^[a-zA-Z][a-zA-Z0-9_]*$ ]]; then
    printf "${RED}Invalid %s name '%s'! Use only letters, digits and _, starting with a letter.${NC}\n" "${kind}" "${name}" 1>&2
    exit 4
  fi
}

function add_workspace () {
  local workspace_name=${1}

  # check if projectmode is flex
  if [[ ${PROJECT_MODE} != "FLEX" ]]; then
    echo_error "This option is only allowed when project mode is FLEX"
    exit 1
  fi

  # check if there is at least one folder inside dir ./apex
  if [[ ! -d "./apex" ]] || [[ -z $(ls -A ./apex) ]]; then
    echo_error "No folders found inside ./apex"
    exit 1
  fi

  # if there is exact one folder inside ./apex then assign it to a variable, otherwise let the user choose a folder
  schema_folders=($(ls -d ./apex/*/))
  if [[ ${#schema_folders[@]} -eq 1 ]]; then
    chosen_folder=${schema_folders[0]}
  else
    echo "Multiple folders found inside ./apex. Please choose one:"
    select chosen_folder in "${schema_folders[@]}"; do
      if [[ -n $chosen_folder ]]; then
        break
      else
        echo "Invalid selection. Please try again."
      fi
    done
  fi

  # the folder name is the schema that replaces ^app_schema
  schema_name=$(basename "${chosen_folder}")
  check_name "schema" "${schema_name}"

  # add workspace folder to chosen folder
  mkdir -p "${chosen_folder}/${workspace_name}"

  # copy template files to setup
  mkdir -p "${targetpath}/workspaces/${workspace_name}"
  cp -rf .dbFlow/scripts/setup/workspaces/workspace/* "${targetpath}/workspaces/${workspace_name}/"

  echo_success "Workspace ${workspace_name} added successfully, workspace creation files created, you can edit or run them now"
  printf "see folder: ${BORANGE}${targetpath}/workspaces/${workspace_name}${NC}\n"
  ls -la "${targetpath}/workspaces/${workspace_name}"

  # loop through files and replace placeholders
  for file in "${targetpath}/workspaces/${workspace_name}"/*; do
    if [[ -f "${file}" ]]; then
      rewrite_file "${file}" "s/\^workspace/${workspace_name}/g;s/\^app_schema/${schema_name}/g"
    fi
  done


}

function add_schema () {
  local schema_name=${1}

  if [[ ${PROJECT_MODE} != "FLEX" ]]; then
    echo_error "This option is only allowed when project mode is FLEX"
    exit 1
  fi

  if [[ -d "db/${schema_name}" ]]; then
    echo_error "Schema ${schema_name} already exists"
    exit 1
  fi

  # count files in users
  file_count=$(printf "%02d" "$(find "${targetpath}/users" -type f | wc -l)")

  # edit files and replace placeholders
  schema_file="${targetpath}/users/${file_count}_create_${schema_name}.sql"
  sed "s/\^schema_name/${schema_name}/g" .dbFlow/scripts/setup/users/01_schema.sql > "${schema_file}"
  rewrite_file "${schema_file}" "s/\^wiz_db_app_user/${schema_name}_depl/g"

  echo_success "Schema ${schema_name} added successfully, schema creation file ${schema_file} created, you can edit or run it now"

  # create folders
  mkdir -p db/"${schema_name}"/{.hooks/{pre,post},sequences,tables/tables_ddl,indexes/{primaries,uniques,defaults},constraints/{primaries,foreigns,checks,uniques},contexts,policies,sources/{types,packages,functions,procedures,triggers},jobs,views,mviews,tests/packages,patch/{private,public},ddl/{init,patch/{pre,post}},dml/{base,init,patch/{pre,post}}}}

  mkdir "apex/${schema_name}"
  mkdir "rest/${schema_name}"

  # no static folder because this is a dbFLux-feature
}

function check_params_and_run_command() {
  pname_argument="-"
  folder_argument="-"

  help_option="NO"
  gen_project_option="NO"
  inst_project_option="NO"
  copy_config_option="NO"
  envonly_option="NO"
  force_option="NO"
  wizard_option="NO"
  apply_option="NO"
  agents_option="NO"
  agents_argument=""
  refresh_rest_option="NO"
  add_workspace_option="NO"
  add_schema_option="NO"

  while getopts_long 'hg:p:s:ic:efwa help generate: add_workspace: add_schema: install copyto: envonly force wizard apply agents refresh-rest-setup' OPTKEY "${@}"; do
      case ${OPTKEY} in
          'h'|'help')
              help_option="YES"
              ;;
          'g'|'generate')
              gen_project_option="YES"
              pname_argument="${OPTARG}"
              ;;
          'p'|'add_workspace')
              add_workspace_option="YES"
              pname_argument="${OPTARG}"
              ;;
          's'|'add_schema')
              add_schema_option="YES"
              pname_argument="${OPTARG}"
              ;;
          'i'|'install')
              inst_project_option="YES"
              ;;
          'c'|'copyto')
              copy_config_option="YES"
              folder_argument="${OPTARG}"
              ;;
          'e'|'envonly')
              envonly_option="YES"
              ;;
          'f'|'force')
              force_option="YES"
              ;;
          'w'|'wizard')
              wizard_option="YES"
              ;;
          'a'|'apply')
              apply_option="YES"
              ;;
          'agents')
              agents_option="YES"
              # an optional value: the next argument, unless it is an option
              agents_argument=""
              if [[ ${OPTIND} -le $# ]] && [[ ${!OPTIND} != -* ]]; then
                agents_argument="${!OPTIND}"
                OPTIND=$(( OPTIND + 1 ))
              fi
              ;;
          'refresh-rest-setup')
              refresh_rest_option="YES"
              ;;
          '?')
              echo_error "INVALID OPTION -- ${OPTARG}" >&2
              usage 10
              ;;
          ':')
              echo_error "MISSING ARGUMENT for option -- ${OPTARG}" >&2
              usage 11
              ;;
          *)
              echo_error "UNIMPLEMENTED OPTION -- ${OPTKEY}" >&2
              usage 12
              ;;
      esac
  done

  # help first
  if [[ ${help_option} == "YES" ]]; then
    usage 0
  fi

  if [[ $# -lt 1 ]]; then
    printf "${RED}No parameters found${NC}\n" 1>&2
    usage 1
  fi

  if [[ ${gen_project_option} == "YES" ]] && [[ ${#pname_argument} -lt 3 ]]; then
    printf "${RED}Missing or to small argument project name (${pname_argument}) for command generate${NC}\n" 1>&2
    usage 2
  fi

  if [[ ${add_workspace_option} == "YES" ]] && [[ ${#pname_argument} -lt 3 ]]; then
    printf "${RED}Missing or to small argument workspace name (${pname_argument}) for command add_worspace${NC}\n" 1>&2
    usage 2
  fi

  if [[ ${add_schema_option} == "YES" ]] && [[ ${#pname_argument} -lt 3 ]]; then
    printf "${RED}Missing or to small argument schema name (${pname_argument}) for command add_schema${NC}\n" 1>&2
    usage 2
  fi
  if [[ ${copy_config_option} == "YES" ]] && [[ ${#folder_argument} -lt 3 ]]; then
    printf "${RED}Missing or to small argument target folder (${folder_argument}) for command copyto${NC}\n" 1>&2
    usage 3
  fi

    ####
  if [[ ${gen_project_option} == "YES" ]] && [[ ${#pname_argument} -gt 2 ]]; then
    check_name "project" "${pname_argument}"
    # Default: use wizard
    if [[ ${wizard_option} != "YES" ]]; then
      wizard ${pname_argument} ${envonly_option} "NO"
    fi
    # the arguments win over the environment (wiz_project_name, env_only)
    wiz_project_name="${pname_argument}"
    env_only="${envonly_option}"
    generate
    exit 0
  fi

  if [[ ${add_workspace_option} == "YES" ]] && [[ ${#pname_argument} -gt 2 ]]; then
    check_name "workspace" "${pname_argument}"
    add_workspace ${pname_argument}
    exit 0
  fi

  if [[ ${add_schema_option} == "YES" ]] && [[ ${#pname_argument} -gt 2 ]]; then
    check_name "schema" "${pname_argument}"
    add_schema ${pname_argument}
    exit 0
  fi

  if [[ ${copy_config_option} == "YES" ]] && [[ ${#folder_argument} -gt 2 ]]; then
    copytopath ${folder_argument}
    exit 0
  fi

  if [[ ${agents_option} == "YES" ]]; then
    manage_agents "${agents_argument}"
    exit 0
  fi

  if [[ ${refresh_rest_option} == "YES" ]]; then
    refresh_rest_setup
    exit 0
  fi

  if [[ ${inst_project_option} == "YES" ]]; then
    install ${force_option}
    exit 0
  fi

  if [[ ${apply_option} == "YES" ]]; then
    if [[ -f "./build.env" ]]; then
      source_build_env ./build.env

      if [[ ${wizard_option} != "YES" ]]; then
        wizard ${PROJECT} ${envonly_option} ${apply_option}
      fi

      write_apply

      echo
      printf "${BGREEN}apply.env successfully written${NC}\n"
      printf "For your daily work I recommend the use of the extension: \n"
      printf "${BLBACK}dbFlux - https://marketplace.visualstudio.com/items?itemName=MaikMichel.dbflow${NC}\n"
      printf "For more information refer to readme: ${CYAN}.dbFlow/readme.md${NC} or the online docs: https://maikmichel.github.io/dbFlow\n"

      exit 0
    else
      printf "${RED}A valid dbFlow project has to exist, before you are able to generate an apply.env file.${NC}\n" 1>&2
      exit 6
    fi
  fi;

  ####

  if [[ $# -gt 0 ]]; then
    printf "${RED}Unknown arguments${NC}\n" 1>&2
    usage 5
  fi
}

# validate params this script was called with
check_params_and_run_command "$@"
