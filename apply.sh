#!/usr/bin/env bash
#echo "Your script args ($#) are: $@"

function usage() {
  echo -e "${BWHITE}.dbFlow/apply.sh${NC} - applies the given build to target database from"
  echo -e "                   depot path, defined in environment. "
  echo ""
  echo -e "${BWHITE}Usage:${NC}"
  echo -e "  ${0} --init --version <label>"
  echo -e "  ${0} --patch --version <label> [--noextract] [--redolog <old-logfile>]"
  echo
  echo -e "${BWHITE}Options:${NC}"
  echo -e "  -h | --help             - Show this screen"
  echo -e ""
  echo -e "  -i | --init             - Flag to install a full installable artifact "
  echo -e "                            schema clearing requires CLEAR_SCHEMA_ON_INIT=YES"
  echo -e "  -p | --patch            - Flag to install an update/patch as artifact "
  echo -e "                            This will apply on top of the target schemas and consists"
  echo -e "                            of the difference defined during build"
  echo -e "  -v | --version <label>  - Required label of version this artifact represents"
  echo -e "  -n | --noextract        - Optional do not move and extract artifact from depot "
  echo -e "                            Can be used to extract files manually or use a already extracted build"
  echo -e "  -r | --redolog          - Optional to redo an installation and skip installation-step already run"
  echo -e "  -s | --stepwise         - Runs the installation interactively step by step"
  echo ""
 	echo -e "${BWHITE}Examples:${NC}"
  echo -e "  ${0} --init --version 1.0.0"
  echo -e "  ${0} --patch --version 1.1.0"
  echo -e "  ${0} --patch --version 1.1.0 --noextract --redolog ../depot/master/old_logfile.log"
  echo

  exit $1
}

# get required functions and vars
source ./.dbFlow/lib.sh

# project settings (build.env) and target-env settings (apply.env), if exist
load_project_env

if [[ -e ./apply.env ]]; then
  validate_passes
fi


# get unavalable text
if [[ -e ./apex/maintence.html ]]; then
  maintence=`cat ./apex/maintence.html`
else
  maintence=`cat .dbFlow/maintence.html`
fi
maintence="<span />${maintence}"

# choose CLI to call
SQLCLI=${SQLCLI:-sqlplus}
CONN_MODE=${CONN_MODE:-SQLNET}
REST_ACCESS_TOKEN=""
REST_ACCESS_TOKEN_EXPIRES_AT=0
REST_TOKEN_EXPIRY_SAFETY_SECONDS=30
REST_USES_OAUTH="${REST_USES_OAUTH:-TRUE}"

basepath=$(pwd)

# get branch name
{ #try
  this_branch=$(git branch --show-current)
} || { # catch
  this_branch="develop"
}

#
AT_LEAST_ON_INSTALLFILE_STARTED="NO"

# initinlize env_vars array
env_vars=()

runfile=""
debug="n"
help="h"
init="n"
patch="n"
version="-"
noextract="n"
redolog=""

# Prints the problems of a rest_compile response as matcher compatible
# lines. $3 is the caller's verdict from rest_response_succeeded: on
# success only compile problems are printed, no fallback error line.
function print_rest_response_as_problem_lines() {
  local json_response="$1"
  local default_fileinfo="${2}:1:1"
  local succeeded="${3:-false}"

  local color_off=""
  local color_orangeb=""
  local color_orange=""
  local color_redb=""
  local color_red=""
  local color_dgray=""

  # if [[ "${DBFLOW_COLOR_ON}" == "true" ]]; then
    color_off="${ESC}${BSE_RESET}"
    color_orangeb="${ESC}${BSE_ORANGEBGR}"
    color_orange="${ESC}${BSE_ORANGE}"
    color_redb="${ESC}${BSE_REDBGR}"
    color_red="${ESC}${BSE_RED}"
    color_dgray="${ESC}${BSE_DGRAY}"
  # fi

  function print_problem_line() {
    local severity="$1"
    local code="$2"
    local fileinfo="$3"
    local message="$4"
    local sev_bg="${color_redb}"
    local sev_fg="${color_red}"
    local msg_fg="${color_red}"

    if [[ "${severity}" == "WARNING" ]]; then
      sev_bg="${color_orangeb}"
      sev_fg="${color_orange}"
      msg_fg="${color_orange}"
    fi

    if [[ -z "${code}" || "${code}" == "-" ]]; then
      printf "%b%s%b %b%s%b\n%b%s%b\n" \
        "${sev_bg}" "${severity}" "${color_off}" \
        "${color_dgray}" "${fileinfo}" "${color_off}" \
        "${msg_fg}" "${message}" "${color_off}"
      return
    fi

    printf "%b%s%b %b%s%b %b%s%b\n%b%s%b\n" \
      "${sev_bg}" "${severity}" "${color_off}" \
      "${sev_fg}" "${code}" "${color_off}" \
      "${color_dgray}" "${fileinfo}" "${color_off}" \
      "${msg_fg}" "${message}" "${color_off}"
  }

  # Prefer jq for robust JSON parsing. Fallback prints raw response.
  if ! command -v jq >/dev/null 2>&1; then
    [[ -z "${json_response}" ]] || echo "${json_response}"
    return 0
  fi

  # 1) Primary path: parse detailed user_errors into matcher compatible lines.
  #    They come with a real error (success:false) and with compile problems
  #    (ORA-24344, success:true, entry status WARNING), see docs/adr/0004.
  #    Entries with status WARNING but without user_errors get one line
  #    from their error_message, labeled with the ORA code it starts with
  #    (none for a statement left unterminated at the end of a file, #91;
  #    "-" stands for no code, as read would merge two tabs in a row).
  #    Entries with status ERROR but without user_errors (an anonymous block
  #    without "/" that took in later code, BLOCK_OVERRUN, #103) get one
  #    line the same way, labeled with the response's code when the message
  #    starts with none; also when the response has warnings, too.
  #    Such an entry points to its file_name when it has one (the @/@@
  #    included file a statement was left open in, #102/#103), else to the
  #    file sent; an older rest_compile sends no file_name.
  local parsed_lines
  if ! parsed_lines=$(jq -r --arg default_file "${default_fileinfo}" '
      . as $response
      | [ .log_results[]? |
        (if (.file_name // "") != "" then (.file_name + ":1:1") else $default_file end) as $entry_file
        | if ((.user_errors // []) | length) > 0 then
          .user_errors[] |
          [
            ((.attribute // "ERROR") | ascii_upcase),
            (.typeid // "ORA-24344"),
            (.fileinfo // $default_file),
            ((.errtext // "Compilation error") | gsub("[\\r\\n]+"; " "))
          ]
        elif (.status // "") == "WARNING" then
          [
            "WARNING",
            (((.error_message // "") | capture("^(?<code>ORA-[0-9]+)").code) // "-"),
            $entry_file,
            ((.error_message // "Compilation error") | gsub("[\\r\\n]+"; " "))
          ]
        elif (.status // "") == "ERROR" then
          [
            "ERROR",
            (((.error_message // "") | capture("^(?<code>ORA-[0-9]+)").code)
              // (if $response.code != null then ($response.code | tostring) else "ORA-ERROR" end)),
            $entry_file,
            ((first([.error_message, $response.cause, $response.message] | map(select(. != null and . != ""))[])
              // "Compilation error") | gsub("[\\r\\n]+"; " "))
          ]
        else
          empty
        end
      ]
      | .[]
      | @tsv
    ' <<< "${json_response}" 2>/dev/null); then
    # Fallback: at least emit raw response so user sees the problem.
    [[ -z "${json_response}" ]] || echo "${json_response}"
    return 0
  fi

  if [[ -n "${parsed_lines}" ]]; then
    while IFS=$'\t' read -r attribute code fileinfo errtext; do
      [[ -n "${attribute}" ]] || continue
      print_problem_line "${attribute}" "${code}" "${fileinfo}" "${errtext}"
    done <<< "${parsed_lines}"
  fi

  [[ "${succeeded}" == "false" ]] || return 0

  # 2) Secondary path: an error without any ERROR log entry (those the
  #    primary path printed) gets one line from the top-level message,
  #    pointing to the file sent.
  if jq -e '[.log_results[]? | select((.status // "") == "ERROR")] | length > 0' >/dev/null 2>&1 <<< "${json_response}"; then
    return 0
  fi

  local fallback_code
  local fallback_message
  fallback_code=$(jq -r 'if .code != null then (.code|tostring) else "ORA-ERROR" end' <<< "${json_response}" 2>/dev/null) || true
  fallback_message=$(jq -r 'first([.log_results[]?.error_message?, .cause?, .message?] | map(select(. != null and . != ""))[]) // "Compilation error"' <<< "${json_response}" 2>/dev/null) || true
  print_problem_line "ERROR" "${fallback_code}" "${default_fileinfo}" "${fallback_message}"
}

# A rest_compile response counts as success only when it is JSON with
# success:true. Anything else (success:false, an HTML error page, an empty
# answer) is a real error and stops the deployment (docs/adr/0004).
function rest_response_succeeded() {
  local json_response="$1"

  if command -v jq >/dev/null 2>&1; then
    jq -e '(.success // false) == true' >/dev/null 2>&1 <<< "${json_response}"
    return $?
  fi

  local compact_response
  compact_response=$(echo "${json_response}" | tr -d '\r\n')
  [[ "${compact_response}" =~ ^[[:space:]]*\{ ]] && [[ "${compact_response}" =~ \"success\"[[:space:]]*:[[:space:]]*true ]]
}

function ensure_rest_access_token() {
  local now
  now=$(date +%s)

  if [[ -n "${REST_ACCESS_TOKEN:-}" ]] && [[ ${REST_ACCESS_TOKEN_EXPIRES_AT:-0} -gt $((now + REST_TOKEN_EXPIRY_SAFETY_SECONDS)) ]]; then
    return 0
  fi

  if ! command -v jq >/dev/null 2>&1; then
    timelog "REST OAuth requires jq to parse token response" "${failure}"
    return 1
  fi

  local token_response
  token_response=$(rest_curl -sS \
    --header "Authorization: Basic ${REST_OAUTH_BASIC_B64}" \
    --data "grant_type=client_credentials" \
    "${REST_OAUTH_TOKEN_URL}")
  local token_rc=$?

  if [[ ${token_rc} -ne 0 ]]; then
    [[ -z "${token_response}" ]] || echo_error "${token_response}"
    timelog "Failed to get OAuth access token from ${REST_OAUTH_TOKEN_URL}" "${failure}"
    return ${token_rc}
  fi

  local access_token
  local expires_in
  access_token=$(jq -r '.access_token // empty' <<< "${token_response}" 2>/dev/null)
  expires_in=$(jq -r '.expires_in // 3600' <<< "${token_response}" 2>/dev/null)

  if [[ -z "${access_token}" ]]; then
    [[ -z "${token_response}" ]] || echo_error "${token_response}"
    timelog "OAuth token response did not contain access_token" "${failure}"
    return 1
  fi

  if [[ ! "${expires_in}" =~ ^[0-9]+$ ]]; then
    expires_in=3600
  fi

  REST_ACCESS_TOKEN="${access_token}"
  REST_ACCESS_TOKEN_EXPIRES_AT=$((now + expires_in))

  return 0
}

REST_DEFINE_NAMES=()
REST_DEFINE_VALUES=()

function reset_rest_defines() {
  REST_DEFINE_NAMES=()
  REST_DEFINE_VALUES=()
}

function register_rest_define() {
  local line="$1"
  local name
  local value
  local index

  if [[ ! "${line}" =~ ^[[:space:]]*[Dd][Ee][Ff][Ii][Nn][Ee][[:space:]]+([A-Za-z_][A-Za-z0-9_]*)[[:space:]]*=[[:space:]]*(.*)$ ]]; then
    return 1
  fi

  name="${BASH_REMATCH[1]}"
  value="${BASH_REMATCH[2]}"

  if [[ "${value}" == \"* ]]; then
    value="${value#\"}"
    value="${value%%\"*}"
  else
    value="${value%%[[:space:]]*}"
  fi

  for index in "${!REST_DEFINE_NAMES[@]}"; do
    if [[ "${REST_DEFINE_NAMES[index]}" == "${name}" ]]; then
      REST_DEFINE_VALUES[index]="${value}"
      return 0
    fi
  done

  REST_DEFINE_NAMES+=("${name}")
  REST_DEFINE_VALUES+=("${value}")
  return 0
}

function substitute_rest_defines() {
  local line="$1"
  local result=""
  local remainder="${line}"
  local prefix
  local name
  local suffix
  local value
  local index
  local found

  while [[ "${remainder}" == *^* ]]; do
    prefix="${remainder%%^*}"
    result+="${prefix}"
    remainder="${remainder#*^}"

    if [[ "${remainder}" =~ ^([A-Za-z_][A-Za-z0-9_]*)(.*)$ ]]; then
      name="${BASH_REMATCH[1]}"
      suffix="${BASH_REMATCH[2]}"
      found=0

      for index in "${!REST_DEFINE_NAMES[@]}"; do
        if [[ "${REST_DEFINE_NAMES[index]}" == "${name}" ]]; then
          value="${REST_DEFINE_VALUES[index]}"
          found=1
          break
        fi
      done

      if [[ ${found} -eq 1 ]]; then
        result+="${value}"
        # SQL*Plus SET CONCAT uses the period as a variable-name separator;
        # it is not part of the substituted value.
        if [[ "${suffix}" == .* ]]; then
          suffix="${suffix:1}"
        fi
        remainder="${suffix}"
      else
        result+="^${name}"
        remainder="${suffix}"
      fi
    else
      result+="^${remainder:0:1}"
      remainder="${remainder:1}"
    fi
  done

  result+="${remainder}"
  printf '%s\n' "${result}"
}

# File-end marker of the REST payload (#102): expand_rest_sql_file writes
# "${REST_FILE_END_MARKER} <file>" on a line of its own after the text of
# every file it expands, <file> relative to the project root. The protocol is
# described at c_file_end_marker in scripts/setup/rest_compile/rest_compile.pks.
REST_FILE_END_MARKER="-- dbflow:end-of-file"

# Prints the resolved path of file $1 relative to the project root. basepath
# is the logical working directory, so both sides are resolved: under a
# symlinked project the prefix would not match otherwise. A file outside the
# project is printed with its absolute resolved path.
function rest_project_relative_path() {
  local file_path
  local root_path
  file_path="$(realpath "$1")" || return 1
  root_path="$(realpath "${basepath}")" || root_path="${basepath}"
  printf '%s\n' "${file_path#"${root_path}"/}"
}

function expand_rest_sql_file() {
  local source_file="$1"
  local source_base="$2"
  local target_file="$3"
  local include_stack="${4:-}"
  local canonical_file
  local next_include_stack
  local line
  local include_file
  local include_path

  canonical_file="$(realpath "${source_file}")" || {
    timelog "REST execution failed: could not resolve SQL file ${source_file}" "${failure}"
    return 1
  }

  if [[ ":${include_stack}:" == *":${canonical_file}:"* ]]; then
    timelog "REST execution failed: recursive SQL include detected at ${source_file}" "${failure}"
    return 1
  fi
  next_include_stack="${include_stack}:${canonical_file}"

  # "|| [[ -n ... ]]" keeps a last line that has no line break
  while IFS= read -r line || [[ -n "${line}" ]]; do
    if [[ "${line}" =~ ^[[:space:]]*@{1,2}([^[:space:];]+)[[:space:]]*$ ]]; then
      include_file="${BASH_REMATCH[1]}"

      if [[ "${include_file}" == /* ]]; then
        include_path="${include_file}"
      else
        include_path="${source_base}/${include_file}"
      fi

      if [[ ! -f "${include_path}" ]]; then
        timelog "REST execution failed: included SQL file ${include_path} does not exist" "${failure}"
        return 1
      fi

      expand_rest_sql_file \
        "${include_path}" \
        "$(dirname "${include_path}")" \
        "${target_file}" \
        "${next_include_stack}" || return 1
    else
      register_rest_define "${line}" || true
      substitute_rest_defines "${line}" >> "${target_file}"
    fi
  done < "${source_file}"

  printf '%s %s\n' "${REST_FILE_END_MARKER}" "$(rest_project_relative_path "${canonical_file}")" >> "${target_file}"

  return 0
}

# rest_driver_prompt <line>
# Prints the text of a PROMPT line of a driver file (case ignored, leading
# blanks allowed, also abbreviated as SQL*Plus allows: PRO, PROM, PROMP), as
# SQL*Plus prints it, and returns 0; returns 1 for any other line. In REST mode
# apply.sh walks a driver file itself and sends only the files it calls, so it
# prints the prompts itself: the apply log then names every file it runs
# (">>> db/<schema>/<path>") or skips, as in SQLNET mode.
function rest_driver_prompt() {
  local line=$1 rc=1 text
  local nocase_was_set=NO
  shopt -q nocasematch && nocase_was_set=YES
  shopt -s nocasematch
  if [[ "${line}" =~ ^[[:space:]]*pro(m(pt?)?)?([[:space:]]+(.*))?$ ]]; then
    text="${BASH_REMATCH[4]}"
    rc=0
  fi
  [[ ${nocase_was_set} == "YES" ]] || shopt -u nocasematch
  [[ ${rc} -eq 0 ]] && printf '%s\n' "${text}"
  return ${rc}
}

function run_sql_file_rest() {
  local targetschema=$1
  local sql_file=$2
  local use_embeded=$3

  if [[ ! -f "${sql_file}" ]]; then
    timelog "REST execution failed: SQL file ${sql_file} does not exist" "${failure}"
    return 1
  fi

  local rel_file
  local source_basename
  local expanded_sql_tmp
  local expanded_sql_file
  local expanded_sql_basename
  local upload_file

  # Embedded driver files use the separate-child upload branch below;
  # standalone wrappers are expanded into one REST payload.

  rel_file="$(rest_project_relative_path "${sql_file}")"

  if [[ "${use_embeded}" == "true" ]]; then
    timelog "Running SQL file ${rel_file} via REST with embeded file calls"

    local line
    local include_file
    local include_path
    local include_has_embedded
    local include_base
    local counter=0
    include_base=$(dirname "${sql_file}")

    while IFS= read -r line; do
      if rest_driver_prompt "${line}"; then
        continue
      elif [[ "${line}" =~ ^[[:space:]]*@@([^[:space:];]+) ]]; then
        include_file="${BASH_REMATCH[1]}"
        include_path="${include_base}/${include_file}"

        if [[ -f "${include_path}" ]]; then
          counter=$((counter+1))
          if grep -Eq '^[[:space:]]*@@([^[:space:];]+)' "${include_path}"; then
            include_has_embedded=true
          else
            include_has_embedded=false
          fi

          run_sql_file_rest "${targetschema}" "${include_path}" "${include_has_embedded}" || return 1
        else
          timelog "REST execution failed: included SQL file ${include_path} does not exist" "${failure}"
          return 1
        fi
      fi
    done < "${sql_file}"

    return 0
  fi

  # The REST endpoint has no access to the client's filesystem. Expand all
  # SQL*Plus @/@@ includes before creating the one-file REST payload. This
  # also preserves statements surrounding an include and supports hook
  # wrappers such as @.hooks/pre/set_stage_ati.sql.
  source_basename="${sql_file##*/}"
  expanded_sql_tmp="$(mktemp "${TMPDIR:-/tmp}/dbflow-rest-expanded.XXXXXX")" || {
    timelog "REST execution failed: could not create expanded SQL file" "${failure}"
    return 1
  }
  expanded_sql_file="${expanded_sql_tmp}.${source_basename}"
  if ! mv "${expanded_sql_tmp}" "${expanded_sql_file}"; then
    rm -f "${expanded_sql_tmp}"
    timelog "REST execution failed: could not name expanded SQL file" "${failure}"
    return 1
  fi
  reset_rest_defines
  if ! expand_rest_sql_file "${sql_file}" "$(dirname "${sql_file}")" "${expanded_sql_file}"; then
    rm -f "${expanded_sql_file}"
    return 1
  fi
  upload_file="${expanded_sql_file}"
  expanded_sql_basename="${expanded_sql_file##*/}"

  copy_debug_artifact "${expanded_sql_file}" "rest_compile_expanded"
  timelog "Running SQL file ${expanded_sql_basename} via REST with expanded file calls"

  if ! command -v zip >/dev/null 2>&1; then
    rm -f "${expanded_sql_file}"
    timelog "REST execution failed: zip command is required for REST compile payloads" "${failure}"
    return 1
  fi

  local payload_dir
  local payload_file
  payload_dir="$(mktemp -d "${TMPDIR:-/tmp}/dbflow-rest-compile.XXXXXX")"
  payload_file="${payload_dir}/payload.zip"

  if ! mkdir -p "${payload_dir}/$(dirname "${rel_file}")" || \
     ! cp "${upload_file}" "${payload_dir}/${rel_file}"; then
    rm -rf "${payload_dir}"
    rm -f "${expanded_sql_file}"
    timelog "REST execution failed: could not stage expanded SQL file ${rel_file}" "${failure}"
    return 1
  fi

  (
    cd "${payload_dir}" && zip -q "${payload_file}" "${rel_file}"
  )
  local zip_rc=$?

  if [[ ${zip_rc} -ne 0 ]]; then
    copy_debug_artifact "${payload_dir}" "rest_compile"
    rm -rf "${payload_dir}"
    rm -f "${expanded_sql_file}"
    timelog "REST execution failed: could not create ZIP payload for ${rel_file}" "${failure}"
    return ${zip_rc}
  fi

  copy_debug_artifact "${payload_dir}" "rest_compile"

  local -a curl_args
  curl_args=(
    -sS
    -X POST
    --header "Content-Type:application/zip"
    --header "file-name:${rel_file}"
  )

  local header_var
  while IFS= read -r header_var; do
    local header_value="${!header_var}"
    if [[ -n "${header_value}" ]]; then
      curl_args+=( --header "${header_value}" )
    fi
  done < <(compgen -A variable REST_HEADER_ | sort)

  if rest_uses_oauth; then
    ensure_rest_access_token
    if [[ $? -ne 0 ]]; then
      rm -rf "${payload_dir}"
      rm -f "${expanded_sql_file}"
      return 1
    fi
    curl_args+=( --header "Authorization: Bearer ${REST_ACCESS_TOKEN}" )
  fi

  if [[ -n "${REST_CLIENT_TOKEN:-}" ]]; then
    curl_args+=( --header "x-dbflow-token: ${REST_CLIENT_TOKEN}" )
  fi

  local curl_response
  curl_response=$(rest_curl "${curl_args[@]}" --data-binary @"${payload_file}" "${REST_SQL_URL}/compile")
  local curl_rc=$?

  rm -rf "${payload_dir}"
  rm -f "${expanded_sql_file}"

  if [[ ${curl_rc} -ne 0 ]]; then
    [[ -z "${curl_response}" ]] || echo "${curl_response}"
    return ${curl_rc}
  fi

  # Print problem lines whenever there are any: real errors (success:false)
  # and compile problems (ORA-24344, success:true). Only success:true goes on.
  # The caller logs the failure line.
  local succeeded=false
  if rest_response_succeeded "${curl_response}"; then
    succeeded=true
  fi

  if [[ "${curl_response}" =~ ^[[:space:]]*\{ ]]; then
    print_rest_response_as_problem_lines "${curl_response}" "${rel_file}" "${succeeded}"
  else
    [[ -z "${curl_response}" ]] || echo "${curl_response}"
  fi

  [[ "${succeeded}" == "true" ]]
}

function run_app_import_rest() {
  local targetappid=$1
  local originalappid=$2


  local expanded_tmp_sql
  expanded_tmp_sql="$(mktemp -u "${log_file}.XXXXXX").imp.sql"

  # Build expanded content from referenced @@ files only.
  # Non-include lines in ${tmp_sql} are ignored by design for app imports.
  # Include paths are resolved relative to the current app folder (PWD)
  # and recursively relative to each included file's folder.
  local expand_failed="false"
  local includes_found="false"
    _dbflow_expand_sql_file() {
      local source_file=$1
      local source_base=$2
      local target_file=$3

      local line
      local include_file
      local include_path

      while IFS= read -r line; do
        if [[ "${line}" =~ ^[[:space:]]*@@([^[:space:];]+) ]]; then
          include_file="${BASH_REMATCH[1]}"

          if [[ "${include_file}" == /* ]]; then
            include_path="${include_file}"
          else
            include_path="${source_base}/${include_file}"
          fi

          if [[ -f "${include_path}" ]]; then
            _dbflow_expand_sql_file "${include_path}" "$(dirname "${include_path}")" "${target_file}"
            if [[ $? -ne 0 ]]; then
              return 1
            fi
          else
            timelog "REST execution failed: included SQL file ${include_path} does not exist" "${failure}"
            return 1
          fi
        else
          printf "%s\n" "${line}" >> "${target_file}"
        fi
      done < "${source_file}"

      return 0
    }

    : > "${expanded_tmp_sql}"

    while IFS= read -r line; do
      if [[ "${line}" =~ ^[[:space:]]*@@([^[:space:];]+) ]]; then
        includes_found="true"
        include_file="${BASH_REMATCH[1]}"

        if [[ "${include_file}" == /* ]]; then
          include_path="${include_file}"
        else
          include_path="$(pwd)/${include_file}"
        fi

        if [[ -f "${include_path}" ]]; then
          _dbflow_expand_sql_file "${include_path}" "$(dirname "${include_path}")" "${expanded_tmp_sql}"
          if [[ $? -ne 0 ]]; then
            expand_failed="true"
            break
          fi
        else
          timelog "REST execution failed: included SQL file ${include_path} does not exist" "${failure}"
          expand_failed="true"
          break
        fi
      fi
    done < "install.sql"

  copy_debug_artifact "${expanded_tmp_sql}" "app_import"

  timelog "Running APP Import file ${expanded_tmp_sql} via REST"

  if [[ -z "${targetappid}" ]]; then
    timelog "REST APP import requires an application ID" "${failure}"
    return 1
  fi

  # No target workspace / schema (#131): rest_compile always imports into the
  # workspace and schema of its own module and rejects any other target.
  local -a curl_args
  curl_args=(
    -sS
    -X POST
    --header "Content-Type:text/plain"
    --header "target-app-id:${targetappid}"
    --header "original-app-id:${originalappid}"

  )

  local header_var
  while IFS= read -r header_var; do
    local header_value="${!header_var}"
    if [[ -n "${header_value}" ]]; then
      curl_args+=( --header "${header_value}" )
    fi
  done < <(compgen -A variable REST_HEADER_ | sort)

  if rest_uses_oauth; then
    ensure_rest_access_token
    if [[ $? -ne 0 ]]; then
      return 1
    fi
    curl_args+=( --header "Authorization: Bearer ${REST_ACCESS_TOKEN}" )
  fi

  if [[ -n "${REST_CLIENT_TOKEN:-}" ]]; then
    curl_args+=( --header "x-dbflow-token: ${REST_CLIENT_TOKEN}" )
  fi

  local curl_response

  curl_response=$(rest_curl "${curl_args[@]}" --data-binary @"${expanded_tmp_sql}" "${REST_SQL_URL}/impapp")
  local curl_rc=$?

  if [[ ${curl_rc} -ne 0 ]]; then
    [[ -z "${curl_response}" ]] || echo_error "${curl_response}"
    return ${curl_rc}
  fi

  rm -f "${expanded_tmp_sql}"

  # Only success:true goes on; anything else stops the deployment (ADR 0004).
  if rest_response_succeeded "${curl_response}"; then
    return 0
  fi

  [[ -z "${curl_response}" ]] || echo_error "${curl_response}"
  return 1
}

function run_sql_file() {
  local targetschema=$1
  local sql_file=$2
  local embeded=$3
  shift 3
  local -a sql_args=( "$@" )

  if [[ "${CONN_MODE}" == "SQLNET" ]]; then    
    "$SQLCLI" -S -L "$(get_connect_string "${targetschema}")" @"${sql_file}" "${sql_args[@]}" < /dev/null
    return $?
  fi

  run_sql_file_rest "${targetschema}" "${sql_file}" ${embeded}
}

function run_sql_block() {
  local targetschema=$1
  local sql_block=$2
  local embeded=${3:-false}
  local source_file=${4:-}

  if [[ "${CONN_MODE}" == "SQLNET" ]]; then
    "$SQLCLI" -S -L "$(get_connect_string "${targetschema}")" <<EOF
${sql_block}
EOF
    return $?
  fi

  local source_basename
  local source_stem
  local source_extension
  local tmp_sql
  if [[ -n "${source_file}" ]]; then
    source_basename="${source_file##*/}"
    if [[ "${source_basename}" == *.* ]]; then
      source_stem="${source_basename%.*}"
      source_extension="${source_basename##*.}"
      tmp_sql="$(mktemp -u "${source_stem}.XXXXXX").${source_extension}"
    else
      tmp_sql="$(mktemp -u "${source_basename}.XXXXXX").sql"
    fi
  else
    tmp_sql="$(mktemp -u "${log_file}.XXXXXX").sql"
  fi
  timelog "Writing to temp file ${tmp_sql}" ${grayed}
  printf "%s\n" "${sql_block}" > "${tmp_sql}"
  copy_debug_artifact "${tmp_sql}" "sql_block"

  run_sql_file_rest "${REST_APP_SCHEMA}" "${tmp_sql}" ${embeded}
  local rc=$?

  rm -f "${tmp_sql}"
  return ${rc}
}

# Runs a SQL block like run_sql_block ($2..), on failure logs the failure
# line $1 and stops the deployment as failure (manage_result exits).
function run_sql_block_or_abort() {
  local failure_line=$1
  shift
  if ! run_sql_block "$@"; then
    timelog "${failure_line}" "${failure}"
    manage_result "failure"
  fi
}

function dbflow_debug_enabled() {
  case "${DBFLOW_DEBUG:-}" in
    1|TRUE|true|YES|yes)
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

function copy_debug_artifact() {
  local artifact_path="$1"
  local artifact_group="$2"
  local debug_group_path

  dbflow_debug_enabled || return 0

  if [[ ! -e "${artifact_path}" ]]; then
    timelog "Debug artifact ${artifact_path} does not exist" "${warning}"
    return 0
  fi

  debug_group_path="${debug_path}/${artifact_group}"
  if ! mkdir -p "${debug_group_path}"; then
    timelog "Could not create debug directory ${debug_group_path}" "${warning}"
    return 0
  fi

  if [[ -d "${artifact_path}" ]]; then
    if ! cp -R "${artifact_path}" "${debug_group_path}/"; then
      timelog "Could not copy debug directory ${artifact_path}" "${warning}"
    fi
  elif ! cp "${artifact_path}" "${debug_group_path}/"; then
    timelog "Could not copy debug file ${artifact_path}" "${warning}"
  fi
}

function resolve_target_app_id() {
  local source_app_id=$1
  local map_string="${APP_ID_MAP:-}"

  if [[ -z "${source_app_id}" ]]; then
    timelog "APP ID resolution failed: source_app_id is empty" "${failure}"
    return 1
  fi

  # If no mapping is provided, use source app id as target app id.
  if [[ -z "${map_string}" ]]; then
    echo "${source_app_id}"
    return 0
  fi

  local pair
  local source_id
  local target_id

  IFS=',' read -ra __app_id_map_pairs <<< "${map_string}"
  for pair in "${__app_id_map_pairs[@]}"; do
    pair="$(echo "${pair}" | tr -d '[:space:]')"
    [[ -n "${pair}" ]] || continue

    if [[ ! "${pair}" =~ ^[0-9]+:[0-9]+$ ]]; then
      timelog "Invalid APP_ID_MAP entry '${pair}'. Expected format <source>:<target>, e.g. 1111:12120" "${failure}"
      return 1
    fi

    source_id="${pair%%:*}"
    target_id="${pair##*:}"

    if [[ "${source_id}" == "${source_app_id}" ]]; then
      echo "${target_id}"
      return 0
    fi
  done

  timelog "No APP ID mapping found for source app ${source_app_id} in APP_ID_MAP" "${failure}"
  return 1
}

function get_app_id_offset() {
  if [[ "${CONN_MODE}" == "SQLNET" ]] && [[ -z "${APP_ID_MAP:-}" ]]; then
    echo "${APP_OFFSET:-0}"
  else
    echo 0
  fi
}


# Keep the logical connection key separate from the APEX parsing schema.
function resolve_apex_target() {
  local app_path=$1
  APEX_TARGET_CONNECTION=${APP_SCHEMA}
  APEX_TARGET_WORKSPACE=${WORKSPACE}
  if [[ ${PROJECT_MODE} == "FLEX" ]]; then
    APEX_TARGET_WORKSPACE=$(basename "$(dirname "${app_path}")")
    APEX_TARGET_CONNECTION=$(get_apex_connection_from_app_path "${app_path}")
  fi
  APEX_TARGET_SCHEMA=${APEX_TARGET_CONNECTION}
  local prefix=${APEX_TARGET_SCHEMA%%_*}
  if [[ ${prefix} =~ ^[0-9]+$ ]]; then
    APEX_TARGET_SCHEMA=${APEX_TARGET_SCHEMA#*_}
  fi
  if [[ ${CONN_MODE} == "REST" ]]; then
    APEX_TARGET_WORKSPACE=${REST_WORKSPACE}
    APEX_TARGET_SCHEMA=${REST_APP_SCHEMA}
    APEX_TARGET_CONNECTION=${REST_APP_SCHEMA}
  else
    APEX_TARGET_WORKSPACE=${APEX_WORKSPACE:-${APEX_TARGET_WORKSPACE}}
    if [[ ${PROJECT_MODE} == "SINGLE" ]]; then
      APEX_TARGET_SCHEMA=${DB_APP_USER}
    fi
  fi
}

# Statements shared by the read-only preflight and the import configuration.
# Call inside a block declaring v_workspace_id and v_schema_count.
function apex_target_validation_sql() {
  local workspace_sql=${APEX_TARGET_WORKSPACE//\'/\'\'}
  local schema_sql=${APEX_TARGET_SCHEMA//\'/\'\'}
  cat <<EOF
  begin
    select workspace_id into v_workspace_id
      from apex_workspaces where workspace = upper('${workspace_sql}');
  exception when no_data_found then
    raise_application_error(-20001, 'APEX workspace ${workspace_sql} not found');
  end;
  select count(*) into v_schema_count from apex_workspace_schemas
    where workspace_name = upper('${workspace_sql}') and schema = upper('${schema_sql}');
  if v_schema_count = 0 then
    raise_application_error(-20002, 'Parsing schema ${schema_sql} is not assigned to workspace ${workspace_sql}');
  end if;
EOF
}

function validate_apex_import_targets() {
  [[ ${CONN_MODE} == "SQLNET" ]] || return 0
  [[ -f ${app_install_file} ]] || return 0
  local line target_id offset sql_block
  while IFS= read -r line || [[ -n ${line} ]]; do
    [[ -f ${line}/install.sql ]] || continue
    resolve_apex_target "${line}"
    local source_id
    source_id=$(basename "${line}")
    if ! target_id=$(resolve_target_app_id "${source_id#f}"); then
      return 1
    fi
    offset=$(get_app_id_offset)
    if [[ ! ${target_id} =~ ^[0-9]+$ || ! ${offset} =~ ^[0-9]+$ ]]; then
      timelog "Invalid APEX application ID or offset for ${line}" "${failure}"
      return 1
    fi
    timelog "APEX target ${line}: Workspace: ${APEX_TARGET_WORKSPACE} Schema: ${APEX_TARGET_SCHEMA} Application: ${target_id} Offset: ${offset} Connection key: ${APEX_TARGET_CONNECTION}"
    sql_block=$(cat <<EOF
whenever sqlerror exit failure rollback
whenever oserror exit failure rollback
set define off
set serveroutput on
declare
  v_workspace_id apex_workspaces.workspace_id%type;
  v_schema_count number;
begin
$(apex_target_validation_sql)
end;
/
exit success
EOF
)
    if ! run_sql_block "${APEX_TARGET_CONNECTION}" "${sql_block}"; then
      timelog "Invalid APEX import target: ${line}" "${failure}"
      return 1
    fi
  done < "${app_install_file}"
}


function check_vars() {
  # validate parameters
  do_exit="NO"

  if [[ -z ${DEPOT_PATH:-} ]]; then
    echo_error "Depotpath not defined"
    do_exit="YES"
  fi

  if [[ -z ${STAGE:-} ]]; then
    echo_error  "Stage not defined"
    do_exit="YES"
  fi

  if [[ "${CONN_MODE}" != "SQLNET" ]] && [[ "${CONN_MODE}" != "REST" ]]; then
    echo_error "CONN_MODE must be SQLNET or REST"
    do_exit="YES"
  fi

  if [[ "${CONN_MODE}" == "REST" ]] && [[ -z ${REST_SQL_URL:-} ]]; then
    echo_error "REST_SQL_URL not defined (required when CONN_MODE=REST)"
    do_exit="YES"
  fi

  if [[ "${CONN_MODE}" == "REST" ]] && ! check_rest_urls_allowed; then
    do_exit="YES"
  fi

  if [[ "${CONN_MODE}" == "REST" ]] && rest_uses_oauth && [[ -z ${REST_OAUTH_TOKEN_URL:-} ]]; then
    echo_error "REST_OAUTH_TOKEN_URL not defined (required when REST_USES_OAUTH=TRUE)"
    do_exit="YES"
  fi

  if [[ "${CONN_MODE}" == "REST" ]] && rest_uses_oauth && [[ -z ${REST_OAUTH_BASIC_B64:-} ]]; then
    echo_error "REST_OAUTH_BASIC_B64 not defined (required when REST_USES_OAUTH=TRUE)"
    do_exit="YES"
  fi

  if [[ "${CONN_MODE}" == "SQLNET" ]] && [[ -z ${DB_APP_USER:-} ]]; then
    echo_error "App-User not defined"
    do_exit="YES"
  fi

  if [[ "${CONN_MODE}" == "SQLNET" ]] && [[ -z ${DB_TNS} ]]; then
    echo_error "TNS not defined"
    do_exit="YES"
  fi


  if [[ -d ${DEPOT_PATH}/${STAGE} ]]; then
    install_source_path=$(get_depot_dir)/${STAGE}
  else
    echo_error "Targetstage ${STAGE} inside ${DEPOT_PATH} is unknown"
    echo_warning "Check your STAGE environment var in apply.env"
    do_exit="YES"
  fi

  if [[ -z ${LOG_PATH:-} ]]; then
    if [[ -f "apply.env" && -z "$(grep 'LOG_PATH=' "apply.env")" ]]; then
      {
        echo ""
        echo "# auto added @${MDATE}"
        echo "# Path to copy logs to after installation"
        echo "LOG_PATH=_logs"
      } >> apply.env

      echo -e "${LWHITE}set LOG_PATH to ${NC}${BWHITE}_logs${NC} ${LWHITE} in your apply.env - please configure as you like with a relative path${NC}"
      LOG_PATH="_logs"
    else
      echo_error "Logpath not defined"
      do_exit="YES"
    fi
  fi




  ####
  if [[ ${do_exit} == "YES" ]]; then
    echo_warning "aborting"
    exit 1;
  fi

  # Defing some vars
  app_install_file=apex_files_${version}.lst
  remove_old_files=remove_files_${version}.lst

  install_target_path=.
  install_source_file=$install_source_path/${mode}_${version}.tar.gz
  install_target_file=$install_target_path/${mode}_${version}.tar.gz

  MDATE=`date "+%Y%m%d%H%M%S"`
  log_file="${MDATE}_dpl_${mode}_${version}.log"

  touch "${log_file}"
  full_log_file="$( cd "$( dirname "${log_file}" )" >/dev/null 2>&1 && pwd )/${log_file}"

  if [[ "${LOG_PATH}" = /* ]]; then
    debug_path="${LOG_PATH}/debug_${version}"
  else
    debug_path="${basepath}/${LOG_PATH}/debug_${version}"
  fi
  if dbflow_debug_enabled; then
    if ! mkdir -p "${debug_path}"; then
      timelog "Could not create debug directory ${debug_path}" "${warning}"
    fi
  fi

  exec 3>&1 4>&2
  exec &> >(tee -a "$log_file")


  # reading defined vars from VAR_LIST
  if [ -n "$VAR_LIST" ]; then
    # set IFS to colon
    IFS=':'

    # lets build an array from that list
    read -ra VAR_ARRAY <<< "$VAR_LIST"

    # reset IFS
    unset IFS

    # build the array to inject in sql hooks
    for var_name in "${VAR_ARRAY[@]}"; do
      env_vars+=( "define $(echo "$var_name" | tr '[:lower:]' '[:upper:]')=\"${!var_name}\" \"UNDEFINED\"" )
    done
  fi
}

function check_params() {
  help_option="NO"
  init_option="NO"
  patch_option="NO"
  version_option="NO"
  version_argument="-"
  noextract_option="NO"
  redolog_option="NO"
  redolog_argument="-"
  stepwise_option="NO"

  while getopts_long 'hipv:nr:s help init patch version: noextract redolog: stepwise' OPTKEY "${@}"; do
      case ${OPTKEY} in
          'h'|'help')
              help_option="YES"
              ;;
          'i'|'init')
              init_option="YES"
              ;;
          'p'|'patch')
              patch_option="YES"
              ;;
          'v'|'version')
              version_option="YES"
              version_argument="${OPTARG}"
              ;;
          'n'|'noextract')
              noextract_option="YES"
              ;;
          'r'|'redolog')
              redolog_option="YES"
              redolog_argument="${OPTARG}"
              ;;
          's'|'stepwise')
              stepwise_option="YES"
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

  # stepwise asks before every step, so it needs someone at the keyboard
  if [[ ${stepwise_option} == "YES" ]] && is_ci_mode; then
    echo_error "CI mode: --stepwise asks before every step and no one can answer here. Run without -s / --stepwise"
    exit 1
  fi

  # Rule 1: init or patch
  if [[ ${init_option} == "NO" ]] && [[ ${patch_option} == "NO" ]]; then
    echo_error "Missing apply mode, init or patch using flags -i or -p"
    usage 2
  fi

  if [[ ${init_option} == "YES" ]] && [[ ${patch_option} == "YES" ]]; then
    echo_error "Build mode can only be init or patch, not both"
    usage 3
  fi

  # Rule 2: we always need a version
  if [[ ${version_option} == "NO" ]] || [[ ${version_argument} == "-" ]]; then
    echo_error "Missing version, use flag --version x.x.x"
    usage 4
  else
    version=${version_argument}
  fi

  # now check dependent params
  if [[ ${init_option} == "YES" ]]; then
    mode="init"
  elif [[ ${patch_option} == "YES" ]]; then
    mode="patch"
  fi

  # now check dependent params
  if [[ ${noextract_option} == "YES" ]]; then
    must_extract="FALSE"
  else
    must_extract="TRUE"
  fi

  if [[ ${redolog_option} == "YES" ]]; then
    oldlogfile=$redolog_argument
  fi
}

function print_info() {
  timelog "Installing    ${BWHITE}${mode} ${version}${NC}"
  timelog "----------------------------------------------------------"
  timelog "Mode:                ${BWHITE}$mode${NC}"
  timelog "Version:             ${BWHITE}${version}${NC}"
  timelog "Log File:            ${BWHITE}${log_file}${NC}"
  timelog "Extract:             ${BWHITE}$must_extract${NC}"
  timelog "Stepwise:            ${BWHITE}${stepwise_option}${NC}"
  if [[ $oldlogfile != "" ]]; then
    timelog "Redolog:             ${BWHITE}$oldlogfile${NC}"
  fi
  timelog "Bash-Version:        ${BWHITE}${BASH_VERSION}${NC}"
  timelog "----------------------------------------------------------"
  timelog "Project:             ${BWHITE}${PROJECT}${NC}"
  if [[ ${PROJECT_MODE} != "FLEX" ]]; then
    timelog "App Schema           ${BWHITE}${APP_SCHEMA}${NC}"
    if [[ ${PROJECT_MODE} != "SINGLE" ]]; then
      timelog "Data Schema:         ${BWHITE}${DATA_SCHEMA}${NC}"
      timelog "Logic Schema:        ${BWHITE}${LOGIC_SCHEMA}${NC}"
    fi
    timelog "Workspace:           ${BWHITE}${WORKSPACE}${NC}"
  fi

  timelog "Schemas:             ${BWHITE}${SCHEMAS[*]}${NC}"
  if [[ -n ${CHANGELOG_SCHEMA} ]]; then
    timelog "----------------------------------------------------------"
    timelog "Changelog Schema:    ${BWHITE}${CHANGELOG_SCHEMA}${NC}"
    timelog "Intent Prefixes:     ${BWHITE}${INTENT_PREFIXES[@]}${NC}"
    timelog "Intent Names:        ${BWHITE}${INTENT_NAMES[@]}${NC}"
    timelog "Intent Else:         ${BWHITE}${INTENT_ELSE}${NC}"
    timelog "Ticket Match:        ${BWHITE}${TICKET_MATCH}${NC}"
    timelog "Ticket URL:          ${BWHITE}${TICKET_URL}${NC}"
  fi

  if [[ -n ${TEAMS_WEBHOOK_URL} ]]; then
    timelog "Teams WebHook:       ${BWHITE}TRUE${NC}"
  fi

  timelog "----------------------------------------------------------"
  timelog "Stage:               ${BWHITE}${STAGE}${NC}"
  timelog "Depot:               ${BWHITE}${DEPOT_PATH}${NC}"
  timelog "Logs :               ${BWHITE}${LOG_PATH}${NC}"
  timelog "Application Offset:  ${BWHITE}${APP_OFFSET}${NC}"
  if [[ -n ${APP_ID_MAP:-} ]]; then
    timelog "Application ID Map:  ${BWHITE}${APP_ID_MAP}${NC}"
  else
    timelog "Application ID Map:  ${BWHITE}none${NC}"
  fi
  if [[ "${CONN_MODE}" == "SQLNET" ]]; then
    timelog "Deployment User:     ${BWHITE}${DB_APP_USER}${NC}"
    timelog "DB Connection:       ${BWHITE}${DB_TNS}${NC}"
  fi
  timelog "Connection Mode:     ${BWHITE}${CONN_MODE}${NC}"
  if [[ "${CONN_MODE}" == "REST" ]]; then
    timelog "REST SQL URL:        ${BWHITE}${REST_SQL_URL}${NC}"
    timelog "REST OAuth URL:      ${BWHITE}${REST_OAUTH_TOKEN_URL}${NC}"
    timelog "REST OAuth Basic:    ${BWHITE}TRUE${NC}"
  fi
  timelog "----------------------------------------------------------"
  timelog
}

function extract_patchfile() {
  if [[ ${must_extract} == "TRUE" ]]; then
    # check if patch exists
    if [[ -e "${install_source_file}" ]]; then
      timelog "${install_source_file} exists"

      # copy patch to _installed
      cp "${install_source_file}" "${install_target_path}"/
    else
      if [[ -e "${install_target_file}" ]]; then
        timelog "${install_target_file} already copied"
      else
        timelog "${install_target_file} not found, nothing to install" "${failure}"
        manage_result "failure"
      fi
    fi

    # extract file
    timelog "extracting file ${install_target_file}"
    tar -zxf "${install_target_file}"


    # the build.env of the artifact: checked like the one of the project, so a
    # failure ends the deployment through manage_result
    if [[ -e ./build.env ]] && ! check_env_file ./build.env; then
      timelog "build.env of ${install_target_file} may only hold assignments and comments" "${failure}"
      manage_result "failure"
    fi

    # the artifact brings the build.env it was built with: load it, then
    # apply.env with the environment overrides again, as at start, so apply.env
    # and the environment still win over build.env (docs/adr/0002). This also
    # determines the schemas again, from the db/ folders just extracted.
    load_project_env
    # apply.env was sourced again: decode its passwords again
    if [[ -e ./apply.env ]]; then
      validate_passes
    fi
  else
    timelog "artifact will not be extracted from depot"
  fi
}

function validate_dbflow_version() {
  if [[ -f "dbFlow_${mode}_${version}.version" ]]; then
    version_apply=$(sed '/^## \[./!d;q' .dbFlow/CHANGELOG.md)
    version_built=$(head -n 1 "dbFlow_${mode}_${version}.version")
    if [[ "${version_apply}" == "${version_built}" ]]; then
      timelog "dbFlow Versions matched"
    else
      timelog "Mismatched Versions build vs apply" "${warning}"
      timelog ":${version_apply}: != :${version_built}:" "${warning}"

      if ! is_ci_mode; then
        read -r -p "$(echo -e "${BORANGE}Version mismatch${NC} - Do you want to proceed? (y/n)" ) " -n 1
        echo    # (optional) move to a new line
        if [[ ! $REPLY =~ ^[Yy]$ ]]
        then
            [[ "$0" = "$BASH_SOURCE" ]] && exit 1 || return 1 # handle exits from shell or function but don't exit interactive shell
        fi
      else
        timelog "Running different dbFlow version in CI mode, so keep on running"
      fi
    fi
  fi
}

# REST mode: warns when the install script copied to db/_setup/rest_compile/
# has another c_version than the submodule's, or is the other mode's script,
# and names the refresh command. Never rewrites the copy and never stops
# (docs/adr/0005).
function validate_rest_compile_copy() {
  [[ "${CONN_MODE}" == "REST" ]] || return 0

  local script copy_dir copy_file other_script copy_version submodule_version
  script=$(rest_compile_install_script)
  copy_dir="db/_setup/rest_compile"
  copy_file="${copy_dir}/${script}"
  other_script=$(rest_compile_other_install_script)

  if [[ ! -f "${copy_file}" ]]; then
    if [[ -f "${copy_dir}/${other_script}" ]]; then
      timelog "${copy_dir} holds ${other_script}, but REST_USES_OAUTH=${REST_USES_OAUTH:-TRUE} needs ${script}" "${warning}"
      timelog "Refresh the copy from the dbFlow submodule with: .dbFlow/setup.sh --refresh-rest-setup" "${warning}"
    fi
    return 0
  fi

  copy_version=$(rest_compile_c_version_of "${copy_file}")
  submodule_version=$(rest_compile_c_version_of ".dbFlow/scripts/setup/rest_compile/${script}")
  if [[ -n "${submodule_version}" ]] && [[ "${copy_version}" != "${submodule_version}" ]]; then
    timelog "${copy_file} is rest_compile ${copy_version:-unknown}, the dbFlow submodule has ${submodule_version}" "${warning}"
    timelog "Refresh the copy from the dbFlow submodule with: .dbFlow/setup.sh --refresh-rest-setup" "${warning}"
    timelog "Then run it again in the target schema to upgrade rest_compile" "${warning}"
  fi
}

function validate_init_mode() {
  # init mode installs a full artifact; schema clearing is guarded separately.
  if [[ "${mode}" == "init" ]]; then
    if ! is_ci_mode && [[ "${version}" != "install" ]]; then
      timelog "You are using init mode. Schema clearing is disabled unless CLEAR_SCHEMA_ON_INIT=YES is set" "${warning}"
      timelog "Inside CI/CD dbFlow runs in CI mode and does not ask: set DBFLOW_JENKINS (any value) or run without a terminal" "${warning}"
      read -r -p "$(echo -e "${RED}Not in CI mode (DBFLOW_JENKINS set or no terminal)${NC} - Do you want to proceed? (y/n)" ) " -n 1
      echo    # (optional) move to a new line
      if [[ ! $REPLY =~ ^[Yy]$ ]]
      then
          [[ "$0" = "$BASH_SOURCE" ]] && exit 1 || return 1 # handle exits from shell or function but don't exit interactive shell
      fi
    else
      timelog "Running init without asking: CI mode (DBFLOW_JENKINS set or no terminal) or version is install"
    fi
  fi
}

function prepare_excludes() {
  if [[ -n ${EXCLUDE_EXEC_DB_PATHES+x} ]] && [[ ${#EXCLUDE_EXEC_DB_PATHES[@]} -gt 0 ]]; then
    timelog "Preparing to exclude: (${BWHITE}${EXCLUDE_EXEC_DB_PATHES[*]}${NC})"

    for schema in "${DBFOLDERS[@]}"
    do
      db_install_file=./db/$schema/${mode}_${schema}_${version}.sql

      if [[ -f "${db_install_file}" ]]; then
        local tmp_install_file="${db_install_file}.tmp"
        local exclude_comment_count=0
        : > "${tmp_install_file}"

        while IFS= read -r line || [[ -n "${line}" ]]; do
          if [[ "${line}" =~ ^[[:space:]]*@@([^[:space:];]+) ]]; then
            local include_path="${BASH_REMATCH[1]}"
            local normalized_include_path="${include_path#./}"
            local must_exclude="NO"

            for exclude_dir in "${EXCLUDE_EXEC_DB_PATHES[@]}"
            do
              local normalized_exclude_dir="${exclude_dir#./}"
              normalized_exclude_dir="${normalized_exclude_dir%/}"

              if [[ -n "${normalized_exclude_dir}" ]] && \
                 ([[ "${normalized_include_path}" == "${normalized_exclude_dir}" ]] || [[ "${normalized_include_path}" == "${normalized_exclude_dir}/"* ]]); then
                must_exclude="YES"
                break
              fi
            done

            if [[ "${must_exclude}" == "YES" ]] && [[ ! "${line}" =~ ^[[:space:]]*-- ]]; then
              line="--${line}"
              exclude_comment_count=$((exclude_comment_count+1))
            fi
          fi

          printf "%s\n" "${line}" >> "${tmp_install_file}"
        done < "${db_install_file}"

        mv "${tmp_install_file}" "${db_install_file}"
        timelog "Excluded ${exclude_comment_count} include(s) in ${db_install_file}"
      fi

    done # schema

  fi
}

function prepare_redo() {
  if [[ -f "${oldlogfile}" ]]; then
    timelog "parsing redolog ${oldlogfile}"

    redo_file="redo_${MDATE}_${mode}_${version}.log"
    grep '^<<< ' "${oldlogfile}" | cat > "${redo_file}"
    rewrite_file "${redo_file}" "s/^<<< //"

    # backup install files
    for schema in "${DBFOLDERS[@]}"
    do

      db_install_file=./db/$schema/${mode}_${schema}_${version}.sql
      if [[ -f $db_install_file ]]; then
        mv "${db_install_file}" "${db_install_file}.org"
      fi
    done # schema

    declare -A map
    while IFS= read -r line; do
      timelog " ... Skipping line $line"
      map[$line]=$line
    done < "${redo_file}"

    for schema in "${DBFOLDERS[@]}"
    do
      old_install_file=./db/$schema/${mode}_${schema}_${version}.sql.org
      db_install_file=./db/$schema/${mode}_${schema}_${version}.sql

      while IFS= read -r line; do
        key=${line/@@/db/$schema/}

        if [[ ${THIS_OS} == "Darwin" ]]; then
          # on macos double bracket lead to failure, for now I can't fix that cause I need assoziative array
          if [ -v map[${key}] ]; then
              line="Prompt skipped redo: $line"
          fi
        else
          if [[ ${map[${key}]+_} ]]; then
              line="Prompt skipped redo: $line"
          fi
        fi
        echo "$line"
      done < "${old_install_file}" > "${db_install_file}"
    done # schema

  fi
}

function remove_dropped_files() {
  timelog "Check if any file should be removed ..."
  if [[ -e $remove_old_files ]]; then
    # loop throug content
    while IFS= read -r line; do
      timelog "Removing file ${line}"
      rm -f "${line}"
    done < "$remove_old_files"
  else
    timelog "No files to remove"
  fi
}

function execute_global_hook_scripts() {
  local entrypath=$1    # pre or post
  local targetschema=""

  timelog "Checking hook ${entrypath}"

  if [[ -d "${entrypath}" ]]; then
    for file in $(ls "${entrypath}" | sort )
    do
      if [[ -f "${entrypath}/${file}" ]]; then
        targetschema=$(get_schema_from_file_name "${file}")
        runfile="${entrypath}/${file}"

        if [[ ${targetschema} != "_" ]]; then
          timelog "executing hook file ${runfile} in ${targetschema}"
          local sql_block
          sql_block=$(cat <<EOF
whenever sqlerror exit failure
define VERSION="${version}"
define MODE="${mode}"

$(
  for element in "${env_vars[@]}"
  do
    echo "$element"
  done
)

set define '^'
set concat on
set concat .
set verify off


set timing on
set trim on
set linesize 2000
set sqlblanklines on
set tab off
set pagesize 9999
set trimspool on

set serveroutput on

Prompt calling file ${runfile}
@${runfile}
EOF
)
          run_sql_block_or_abort "ERROR when executing ${runfile}" \
            "${targetschema}" "${sql_block}" false "${runfile}"

        else
          timelog "no schema found to execute hook file ${runfile} target schema has to be a part of filename" "${warning}"
        fi
      fi
    done
  fi
}

function clear_db_schemas_on_init() {
  if [[ "${mode}" == "init" ]]; then
    if [[ "${CLEAR_SCHEMA_ON_INIT:-}" == "YES" ]]; then
      [[ ${stepwise_option} == "NO" ]] || ask_step "${RED}INIT! > clear schemas${NC}"
      timelog "INIT - Mode, Schemas will be cleared because CLEAR_SCHEMA_ON_INIT=YES"
      # loop through schemas reverse
      for (( idx=${#SCHEMAS[@]}-1 ; idx>=0 ; idx-- )) ; do
        local schema=${SCHEMAS[idx]}
        # On init mode schema content will be dropped
        timelog "DROPPING ALL OBJECTS on schema ${schema}"
        if ! run_sql_file "${schema}" ".dbFlow/lib/drop_all.sql" false; then
          timelog "ERROR when clearing schema ${schema}, see the output above (missing privilege or an object drop_all can't handle)" "${failure}"
          manage_result "failure"
        fi
        timelog "DROPPED ALL OBJECTS from schema ${schema}"
      done
    else
      timelog "INIT - Mode, Schemas will not be cleared because CLEAR_SCHEMA_ON_INIT is not set to YES" "info"
    fi
  fi
}

# build.sh writes <mode>_<schema>_<version>.sql for every schema folder it
# puts into an artifact, init or patch. A folder db/<schema> in the artifact
# without it means the build missed the schema (#107): stop before anything
# changes the target. An artifact without db/<schema> (APEX/REST only, a patch
# without db changes, --onefile) is fine. Looks at the artifact, not the
# working dir, which may be a checkout with db/.
function validate_schema_install_files() {
  [[ ${must_extract} == "TRUE" ]] || return 0

  # Without build.env no schema is known and nothing would be installed (#160).
  # FLEX takes the schemas from the folders in db/, there may be none.
  if [[ ${PROJECT_MODE:-} != "FLEX" && ${#SCHEMAS[@]} -eq 0 ]]; then
    timelog "No schema is configured: build.env is missing in this directory and in ${mode}_${version}.tar.gz, or it sets no schema. Copy build.env here or build the artifact with --transferall" "${failure}"
    manage_result "failure"
  fi

  local entries folders folder schema known db_install_file missing=() unknown=()
  entries=$(tar -tzf "${install_target_file}" | sed 's:^\./::')
  # db/<folder> of every entry below db/, compared as text, not as a pattern
  folders=$( (grep '^db/[^/]*/' <<< "${entries}" || true) | cut -d/ -f1-2)

  for schema in "${DBFOLDERS[@]}"
  do
    db_install_file="db/${schema}/${mode}_${schema}_${version}.sql"
    if grep -qxF "db/${schema}" <<< "${folders}" && ! grep -qxF "${db_install_file}" <<< "${entries}"; then
      missing+=("${db_install_file}")
    fi
  done

  # an install file of a folder that is no schema of this project would be
  # skipped without a word (#160)
  while IFS= read -r folder; do
    folder=${folder#db/}
    [[ -n ${folder} ]] || continue
    db_install_file="db/${folder}/${mode}_${folder}_${version}.sql"
    grep -qxF "${db_install_file}" <<< "${entries}" || continue
    known="NO"
    for schema in "${DBFOLDERS[@]}"; do
      [[ ${schema} != "${folder}" ]] || known="YES"
    done
    [[ ${known} == "YES" ]] || unknown+=("${db_install_file}")
  done <<< "$(sort -u <<< "${folders}")"

  if [[ ${#unknown[@]} -gt 0 ]]; then
    timelog "Artifact ${mode}_${version}.tar.gz has install files for schemas build.env does not name: ${unknown[*]}" "${failure}"
    manage_result "failure"
  fi

  if [[ ${#missing[@]} -gt 0 ]]; then
    timelog "Artifact ${mode}_${version}.tar.gz has schema folders without install file: ${missing[*]}" "${failure}"
    manage_result "failure"
  fi
}

function validate_connections() {
  # loop through schemas
  for schema in "${SCHEMAS[@]}"
  do
    check_connection "${schema}"
    # SINGLE over SQLNET: stop before any step when the folder names a
    # user DB_APP_USER may still proxy to (leftover proxy setup, ADR 0007)
    check_single_folder_is_label "${schema}"
  done
}

function install_db_schemas() {
  cd "${basepath}" || exit

  # execute all files in global pre path
  execute_global_hook_scripts "db/.hooks/pre"
  execute_global_hook_scripts "db/.hooks/pre/${mode}"

  cd db || exit

  timelog "Start installing schemas"
  # loop through schemas
  for schema in "${DBFOLDERS[@]}"
  do
    if [[ -d ${schema} ]]; then
      cd "${schema}" || exit

      [[ ${stepwise_option} == "NO" ]] || ask_step "Install Schema ${schema}"

      # now executing main installation file if exists
      db_install_file="${mode}_${schema}_${version}.sql"
      # exists db install file
      if [[ -e $db_install_file ]]; then
        if [[ "${CONN_MODE}" == "REST" ]]; then
          timelog "Installing objects of folder $schema to ${WKSP_APEXDX} using ${REST_SQL_URL}"
        else
          timelog "Installing objects of folder $schema to ${DB_APP_USER} on ${DB_TNS}"
        fi

        # uncomment cleaning scripts specific to this stage/branch ex:--test or --acceptance
        rewrite_file "${db_install_file}" "s:--$STAGE:Prompt uncommented cleanup for stage $STAGE\n:g"

        runfile=${db_install_file}
        AT_LEAST_ON_INSTALLFILE_STARTED="YES"
        if ! run_sql_file "${schema}" "${db_install_file}" true "${version}" "${mode}"; then
          runfile=""
          timelog "ERROR when executing db/${schema}/${db_install_file}" "${failure}"
          manage_result "failure"
        fi
        runfile=""

      else
        timelog "File db/$schema/$db_install_file does not exist"
      fi

      cd ..
    fi
  done

  cd ..


  # execute all files in global post path
  execute_global_hook_scripts "db/.hooks/post"
  execute_global_hook_scripts "db/.hooks/post/${mode}"
}

function set_rest_publish_state() {
  cd "${basepath}" || exit
  local publish=$1
  if [[ -d "rest" ]]; then
    local appschema=${APP_SCHEMA}

    local -a folders=()
    if [[ ${PROJECT_MODE} == "FLEX" ]]; then
      while IFS= read -r d; do
        folders+=( "$(get_rest_schema_from_folder "${d}")/modules" )
      done < <(find rest -maxdepth 1 -mindepth 1 -type d | sort -f)
    else
      folders=( "modules" )
    fi

    local fldr
    for fldr in "${folders[@]}"; do
      if [[ ${PROJECT_MODE} == "FLEX" ]]; then
        appschema=${fldr/\/modules/}
      fi
      local -a modules=()
      if [[ -d "rest/$fldr" ]]; then
        while IFS= read -r mods; do
          local mbase
          local module_def
          mbase=$(basename "${mods}")
          module_def="${mods}/${mbase}.module.sql"

          # A REST module is valid only if a file named
          # <module-folder>/<module-folder>.module.sql exists.
          if [[ -f "${module_def}" ]]; then
            timelog "Setting REST publish state ${publish} for module ${mbase} in schema ${appschema}"
            modules+=( "${mbase}" )
          fi
        done < <(find "rest/$fldr" -maxdepth 1 -mindepth 1 -type d | sort -f)

        if [[ ${#modules[@]} -eq 0 ]]; then
          timelog "No REST modules with '*.module.sql' definition found in rest/${fldr}" "info"
          continue
        fi

        local sql_block
        sql_block=$(cat <<EOF
          whenever sqlerror exit failure
          set define off;
          set serveroutput on;
          $(
            for element in "${modules[@]}"
            do
              echo "Declare"
              echo "  ex_schema_not_enabled exception;"
              echo "  PRAGMA EXCEPTION_INIT(ex_schema_not_enabled, -20012);"
              echo "Begin"
              echo "  dbms_output.put_line('setting publish state to ${publish} for REST module ${element} for schema ${appschema}...');"
              echo "  ords.publish_module(p_module_name  => '${element}',"
              echo "                      p_status       => '${publish}');"
              echo "Exception"
              echo "  when ex_schema_not_enabled then"
              echo "    dbms_output.put_line((chr(27) || '[31m') || sqlerrm || (chr(27) || '[0m'));"
              echo "  when no_data_found then"
              echo "    dbms_output.put_line((chr(27) || '[31m') || 'REST Modul: ${element} not found!' || (chr(27) || '[0m'));"
              echo "End;"
              echo "/"
            done
          )

EOF
)

        # A failure stops the deployment, also when publishing at its end (#89).
        local failure_line="ERROR when setting REST publish state ${publish} for schema ${appschema}"
        if [[ "${publish}" == "PUBLISHED" ]]; then
          failure_line+=": the deployment itself was installed, only publishing the REST modules failed (publish them manually or redeploy)"
        fi
        run_sql_block_or_abort "${failure_line}" "${appschema}" "${sql_block}"
      fi
    done
  else
    timelog "Directory rest does not exist" "${warning}"
  fi

  cd "${basepath}" || exit
}


function set_apps_unavailable() {
  cd "${basepath}" || exit

  if [[ -d "apex" ]]; then

    depth=1
    if [[ ${PROJECT_MODE} == "FLEX" ]]; then
      depth=3
    fi

    for d in $(find apex -maxdepth ${depth} -mindepth ${depth} -type d)
    do
      local app_name=$(basename "${d}")
      local l_app_id=${app_name/f}
      local l_app_id_offset
      resolve_apex_target "${d}"
      local l_workspace=${APEX_TARGET_WORKSPACE}
      local l_appschema=${APEX_TARGET_SCHEMA}
      local l_connection=${APEX_TARGET_CONNECTION}

      l_app_id=$(resolve_target_app_id "${l_app_id}")
      if [[ $? -ne 0 ]] || [[ -z "${l_app_id}" ]]; then
        exit 3
      fi
      l_app_id_offset=$(get_app_id_offset)
      if [[ ${CONN_MODE} == "REST" ]]; then
        l_workspace=${REST_WORKSPACE}
        l_appschema=${REST_APP_SCHEMA}
      fi

      timelog "Disabling APEX-App ${l_app_id} in workspace ${l_workspace} for schema ${l_appschema}..."

      local sql_block
      sql_block=$(cat <<EOF
      whenever sqlerror exit failure
      set serveroutput on;
      set define off;
      Declare
        v_application_id  apex_application_build_options.application_id%type := ${l_app_id} + nvl(${l_app_id_offset}, 0);
        v_workspace_id    apex_workspaces.workspace_id%type;
      Begin
        select workspace_id
          into v_workspace_id
          from apex_workspaces
          where workspace = upper('${l_workspace}');

        apex_application_install.set_workspace_id(v_workspace_id);
        apex_util.set_security_group_id(p_security_group_id => apex_application_install.get_workspace_id);

        apex_util.set_application_status(p_application_id     => v_application_id,
                                          p_application_status => 'UNAVAILABLE',
                                          p_unavailable_value  => '${maintence}' );

        dbms_output.put_line('.. APP: '|| v_application_id || ' has been disabled');

        -- check translated Applications additionally
        for cur in ( select translated_application_id, translated_app_language
                       from apex_application_trans_map
                      where primary_application_id = v_application_id
                      order by translated_application_id)
        loop
          begin
            apex_util.set_application_status(p_application_id     => cur.translated_application_id,
                                             p_application_status => 'UNAVAILABLE',
                                             p_unavailable_value  => '${maintence}' );
            dbms_output.put_line('.... Translated APP: '|| cur.translated_application_id || ' (' || cur.translated_app_language || ') has been disabled');
          exception
            when others then
              if sqlerrm like '%Application not found%' then
                dbms_output.put_line( 'Application: '||upper(cur.translated_application_id)||' probably not published!');
              else
                raise;
              end if;
          end;
        end loop;
      Exception
        when no_data_found then
          dbms_output.put_line('Workspace: '||upper('${l_workspace}')||' not found!');
        when others then
          if sqlerrm like '%Application not found%' then
            dbms_output.put_line('Application: '||upper(v_application_id)||' not found!');
          else
            raise;
          end if;
End;
/

EOF
)
      # Deploying while the app is still available is not safe: stop (#89).
      run_sql_block_or_abort "ERROR when setting APEX-App ${l_app_id} unavailable" "${l_connection}" "${sql_block}"

    done
  else
    timelog "Directory apex does not exist" "${warning}"
  fi

}

function set_apps_available() {
  cd "${basepath}" || exit

  if [[ -d "apex" ]]; then

    depth=1
    if [[ ${PROJECT_MODE} == "FLEX" ]]; then
      depth=3
    fi

    for d in $(find apex -maxdepth ${depth} -mindepth ${depth} -type d)
    do
      local l_app_name=$(basename "${d}")
      local l_app_id=${l_app_name/f}
      local l_app_id_offset
      resolve_apex_target "${d}"
      local l_workspace=${APEX_TARGET_WORKSPACE}
      local l_appschema=${APEX_TARGET_SCHEMA}
      local l_connection=${APEX_TARGET_CONNECTION}

      l_app_id=$(resolve_target_app_id "${l_app_id}")
      if [[ $? -ne 0 ]] || [[ -z "${l_app_id}" ]]; then
        exit 3
      fi
      l_app_id_offset=$(get_app_id_offset)
      if [[ ${CONN_MODE} == "REST" ]]; then
        l_workspace=${REST_WORKSPACE}
        l_appschema=${REST_APP_SCHEMA}
      fi

      # Enable only Applications which were not part of the current deployment process
      if grep -q "\b${l_app_name}\b" "${app_install_file}"; then
        timelog "App ${l_app_id} not enabled; included in deployment. Publish translated apps manually using hooks."
      else
        timelog "enabling APEX-App ${l_app_id} in workspace ${l_workspace} for schema ${l_appschema}..."
        local sql_block
        sql_block=$(cat <<EOF
whenever sqlerror exit failure
set serveroutput on;
set define off;

Declare
  v_application_id  apex_application_build_options.application_id%type := ${l_app_id} + nvl(${l_app_id_offset}, 0);
  v_workspace_id    apex_workspaces.workspace_id%type;
  l_text            varchar2(100);
Begin

  select workspace_id
    into v_workspace_id
    from apex_workspaces
    where workspace = upper('${l_workspace}');

  apex_application_install.set_workspace_id(v_workspace_id);
  apex_util.set_security_group_id(p_security_group_id => apex_application_install.get_workspace_id);

  begin
    select substr(unavailable_text, 1, 50)
      into l_text
      from apex_applications
    where application_id = v_application_id;

    -- only enable, what has been disabled by dbFlow with the marker "<span />"
    if (apex_util.get_application_status(p_application_id => v_application_id) = 'UNAVAILABLE' and l_text like '<span />%') then

      apex_util.set_application_status(p_application_id     => v_application_id,
                                      p_application_status => 'AVAILABLE_W_EDIT_LINK',
                                      p_unavailable_value  => null );

      dbms_output.put_line('.. APP: '|| v_application_id || ' has been enabled');


      -- check translated Applications additionally
      for cur in ( select translated_application_id, translated_app_language
                      from apex_application_trans_map
                    where primary_application_id = v_application_id )
      loop
        begin
          apex_util.set_application_status(p_application_id     => cur.translated_application_id,
                                          p_application_status => 'AVAILABLE_W_EDIT_LINK',
                                          p_unavailable_value  => null );

          dbms_output.put_line('.... Translated APP: '|| cur.translated_application_id || ' (' || cur.translated_app_language || ') has been enabled');
        exception
          when others then
            if sqlerrm like '%Application not found%' then
              dbms_output.put_line((chr(27) || '[31m') || 'Application: '||upper(v_application_id)||' probably not published!' || (chr(27) || '[0m'));
            else
              raise;
            end if;
        end;
      end loop;
    end if;
  exception
    when no_data_found then
      dbms_output.put_line((chr(27) || '[31m') || 'Application: '||upper(v_application_id)||' not found!' || (chr(27) || '[0m'));
  end;
Exception
  when no_data_found then
    dbms_output.put_line((chr(27) || '[31m') || 'Workspace: '||upper('${l_workspace}')||' not found!' || (chr(27) || '[0m'));
End;
/
EOF
)
        # Cleanup at the end of the deployment: report and carry on (#89).
        if ! run_sql_block "${l_connection}" "${sql_block}"; then
          timelog "ERROR when setting APEX-App ${l_app_id} available" "${failure}"
        fi
      fi # grep
    done


  else
    timelog "Directory apex does not exist" "${warning}"
  fi

}

function install_apps() {

  cd "${basepath}" || exit

  # app install
  # exists app_install_file
  if [[ -e $app_install_file ]]; then
    timelog "Installing APEX-Apps ..."
    # loop throug content
    while IFS= read -r line || [[ -n ${line} ]]; do
      if [[ -e ${line}/install.sql ]]; then
        local app_name=$(basename "${line}")
        local app_id=${app_name/f}

        resolve_apex_target "${line}"
        local workspace=${APEX_TARGET_WORKSPACE}
        local appschema=${APEX_TARGET_SCHEMA}
        local app_connection=${APEX_TARGET_CONNECTION}

        cd "${line}" || exit
        if [[ $(uname) == "Darwin" ]]; then
          # on macos the -P parameter does not exist for grep, so we use sed instead
          local original_app_id=$(grep -oE "p_default_application_id=>([^[:space:]]+)" "application/set_environment.sql" | sed 's/.*>\(.*\)/\1/')
        else
          local original_app_id=$(grep -oP 'p_default_application_id=>\K\d+' "application/set_environment.sql")
        fi

        # Preserve the SQL-literal escaping from the export (including doubled quotes).
        local original_app_alias_sql
        if [[ ${CONN_MODE} == "SQLNET" ]]; then
          original_app_alias_sql=$(sed -nE \
          -e "s/^[[:space:]]*,?p_alias[[:space:]]*=>[[:space:]]*nvl\\([[:space:]]*wwv_flow_application_install\\.get_application_alias[[:space:]]*,[[:space:]]*'(([^']|'')*)'[[:space:]]*\\).*/\\1/p" \
          -e "s/^[[:space:]]*,?p_alias[[:space:]]*=>[[:space:]]*'(([^']|'')*)'.*/\\1/p" \
          application/create_application.sql)
        fi
        if [[ ${CONN_MODE} == "SQLNET" && -z ${original_app_alias_sql} ]]; then
          timelog "Cannot read exported application alias for ${line}" "${failure}"
          exit 3
        fi

        # begin .hooks/pre
        if [[ -d ".hooks/pre" ]]; then
          for pre_hook in .hooks/pre/*.sh; do
            [[ -e "${pre_hook}" ]] || continue
            timelog "Running hook ${pre_hook}" "${info}"
            "${pre_hook}"
          done
        fi
        # end .hooks/pre

        local target_app_id
        if ! target_app_id=$(resolve_target_app_id "${app_id}") || [[ -z "${target_app_id}" ]]; then
          timelog "ERROR when resolving target app id for source app ${app_id}" "${failure}"
          exit 3
        fi
        local app_id_offset
        app_id_offset=$(get_app_id_offset)

        if [[ "${CONN_MODE}" == "SQLNET" ]]; then
          timelog "Installing $line Num: ${target_app_id} Workspace: ${workspace} Schema: ${appschema} Original Num: ${original_app_id}"

          local sql_block
          local schema_sql=${appschema//\'/\'\'}
          sql_block=$(cat <<EOF
whenever sqlerror exit failure rollback
whenever oserror exit failure rollback
define VERSION="${version}"
define MODE="${mode}"

set define '^'
set concat on
set concat .
set verify off

set serveroutput on

Prompt Workspace: ${workspace}
Prompt Application: ${target_app_id}
declare
  v_workspace_id	apex_workspaces.workspace_id%type;
  v_schema_count number;
  v_alias_conflicts number;
begin
$(apex_target_validation_sql)

  apex_application_install.set_workspace_id(v_workspace_id);

  apex_application_install.set_application_id(${target_app_id} + nvl(${app_id_offset}, 0));

  if nvl(${app_id_offset}, 0) > 0 or ${target_app_id} != nvl(${original_app_id}, 0) then
    dbms_output.put_line((chr(27) || '[33m') || 'Original APP ID differs from Target APP ID. Generating Offset.' || (chr(27) || '[0m'));
    apex_application_install.generate_offset;
    -- Keep the export alias if it is free or already belongs to the target app.
    select count(*) into v_alias_conflicts
      from apex_applications
      where upper(alias) = upper('${original_app_alias_sql}')
        and application_id <> ${target_app_id} + nvl(${app_id_offset}, 0);
    if v_alias_conflicts > 0 then
      apex_application_install.set_application_alias('${target_app_id}_${app_id_offset}');
    end if;
  end if;

  apex_application_install.set_schema(upper('${schema_sql}'));
end;
/

@@install.sql

EOF
)
          if ! run_sql_block "${app_connection}" "${sql_block}" true; then
            timelog "ERROR when executing ${line}" "${failure}"
            exit 3
          fi
        else
          timelog "Installing $line using REST API Num: ${target_app_id} Original Num: ${original_app_id}"
          if ! run_app_import_rest "${target_app_id}" "${original_app_id}"; then
            timelog "ERROR when executing ${line}" "${failure}"
            exit 3
          fi
        fi

        # begin .hooks/post
        if [[ -d ".hooks/post" ]]; then
          for post_hook in .hooks/post/*.sh; do
            [[ -e "${post_hook}" ]] || continue
            timelog "Running hook ${post_hook}" "${info}"
            "${post_hook}"
          done
        fi
        # end .hooks/post

        cd "${basepath}" || exit
      fi

    done < "$app_install_file"
  else
    timelog "File $app_install_file does not exist" "${warning}"
  fi

  cd "${basepath}" || exit
}


# Function to install REST-Services
#######################################

function install_rest() {
  cd "${basepath}" || exit

  rest_install_file=rest_${mode}_${version}.sql

  if [[ -d rest ]]; then

    depth=0
    if [[ ${PROJECT_MODE} == "FLEX" ]]; then
      depth=1
    fi

    for d in $(find rest -maxdepth ${depth} -mindepth ${depth} -type d)
    do
      cd "${d}" || exit

      if [[ -f ${rest_install_file} ]]; then

        local appschema=${APP_SCHEMA}
        if [[ ${PROJECT_MODE} == "FLEX" ]]; then
          appschema=$(get_rest_schema_from_folder "${d}")
        fi

        timelog "Installing REST-Services ..."
        local sql_block
        sql_block=$(cat <<EOF

define VERSION="${version}"
define MODE="${mode}"

set define '^'
set concat on
set concat .
set verify off

Prompt calling file ${instfile}
@@${rest_install_file}

EOF
)

        if ! run_sql_block "${appschema}" "${sql_block}" true
        then
          timelog "ERROR when executing $line" "${failure}"
          exit 1
        fi
      fi

      cd "${basepath}" || exit
    done

  else
    timelog "Directory rest does not exist"
  fi

  cd "${basepath}" || exit
}


# when changelog is found and changelog template is defined then
# execute template on configured schema build.env:CHANGELOG_SCHEMA=?
function process_changelog() {
  chlfile=changelog_${mode}_${version}.md
  tplfile=reports/changelog/template.sql
  if [[ -f ${chlfile} ]]; then
    timelog "Changelog found"

    if [[ -f "${tplfile}" ]]; then
      timelog "Template file found"

      if [[ -n ${CHANGELOG_SCHEMA} ]]; then
        timelog "changelog schema '${CHANGELOG_SCHEMA}' is configured"

        # now gen merged sql file
        create_merged_report_file "${chlfile}" "${tplfile}" "${chlfile}.sql"

        # and run
        local sql_block
        sql_block=$(cat <<EOF

Prompt executing changelog file ${chlfile}.sql
@@${chlfile}.sql

EOF
)
        if ! run_sql_block "${CHANGELOG_SCHEMA}" "${sql_block}" true
        then
          timelog "ERROR when runnin ${chlfile}.sql" "${failure}"
          exit 1
        # else
        #   rm "${chlfile}.sql"
        fi
      else
        timelog "changelog schema is NOT configured"
      fi
    else
      timelog "No templatefile found"
    fi
  else
    timelog "No changelog ${chlfile} found"
  fi
}

# when releasenotes are found and release_note template is defined then
# execute template on configured schema build.env:RELEASENOTES_SCHEMA=?
function process_release_notes() {
  rlsnfile=release_notes_${mode}_${version}.md
  tplfile=reports/release_notes/template.sql
  if [[ -f ${rlsnfile} ]]; then
    timelog "Release note found"

    if [[ -f "${tplfile}" ]]; then
      timelog "Template file found"

      if [[ ${PROJECT_MODE} == "SINGLE" ]]; then
        RELEASENOTES_SCHEMA=${APP_SCHEMA}
        timelog "Release note schema set to '${APP_SCHEMA}' because project mode is SINGLE"
      fi

      if [[ -n ${RELEASENOTES_SCHEMA} ]]; then
        timelog "Release note schema '${RELEASENOTES_SCHEMA}' is configured"

        # now gen merged sql file
        create_merged_report_file "${rlsnfile}" "${tplfile}" "${rlsnfile}.sql"

        # and run
        local sql_block
        sql_block=$(cat <<EOF

Prompt executing release_notes file ${rlsnfile}.sql
@@${rlsnfile}.sql

EOF
)
        if ! run_sql_block "${RELEASENOTES_SCHEMA}" "${sql_block}" true
        then
          timelog "ERROR when runnin ${rlsnfile}.sql" "${failure}"
          exit 1
        else
          rm "${rlsnfile}.sql"
        fi
      else
        timelog "RELEASENOTES_SCHEMA is NOT configured"
      fi
    else
      timelog "No template file found"
    fi
  else
    timelog "No release note ${rlsnfile} found"
  fi
}

function post_message_to_teams() {
  cd "${basepath}" || exit

  local TITLE=$1
  local COLOR=$2
  local TEXT=$3

  if [ -z "${TEAMS_WEBHOOK_URL}" ]
  then
    timelog "No webhook_url specified."
  else
    # Convert formating.
    MESSAGE=$( echo "${TEXT}" | sed 's/"/\"/g' | sed "s/'/\'/g" )
    JSON="{\"title\": \"${TITLE}\", \"themeColor\": \"${COLOR}\", \"text\": \"${MESSAGE}\" }"

    timelog "Posting to url: ${JSON} "
    # Post to Microsoft Teams.
    curl -H "Content-Type: application/json" -d "${JSON}" "${TEAMS_WEBHOOK_URL}"

  fi
}

function process_logs() {
  local target_move=$1
  local view_output=$2

  # Send stdout back to stdin
  exec >&3 2>&4
  #exec 1>&0

  # remove colorcodes from file
  echo "Processing logs"
  cat "${full_log_file}" | sed -r "s/\x1B\[([0-9]{1,3}((;[0-9]{1,3})*)?)?[m|K]//g" > "${full_log_file}.colorless"
  rm "${full_log_file}"
  mv "${full_log_file}.colorless" "${full_log_file}"

  local lfile=$(basename "${full_log_file}")

  # write definition to current apply.env
  if [[ -f "apply.env" && -z "$(grep 'LOG_PATH=' "apply.env")" ]]; then
    {
    echo ""
    echo "# auto added @${MDATE}"
    echo "# Path to copy logs to after installation"
    echo "LOG_PATH=_logs"
    } >> apply.env
    echo -e "${LWHITE}set LOG_PATH to ${NC}${BWHITE}_logs${NC} ${LWHITE} in your apply.env - please configure as you like with a relative path${NC}"
    LOG_PATH="_logs"
  fi


  # create path if needed
  [[ -d "${LOG_PATH}" ]] || mkdir "${LOG_PATH}"

  # create succcess or failure subfolder
  [[ -d "${LOG_PATH}/${target_move}" ]] || mkdir "${LOG_PATH}/${target_move}"


  # rm tarball
  rm ${install_target_file}

  # move all artifacts
  mv ./*"${mode}"*"${version}"* "${target_relative_path}"

  view_output="${target_relative_path}/$(basename "${full_log_file}")"
  echo_debug "view output: \"${view_output}\""
}

function manage_result() {
  cd "${basepath}" || exit

  local target_move=$1
  target_relative_path=${LOG_PATH}/${target_move}/${version}
  target_finalize_path=${basepath}/${target_relative_path}

  # create path if not exists
  [ -d "${target_finalize_path}" ] || mkdir -p "${target_finalize_path}"

  # notify
  timelog "${mode} ${version} moved to ${target_finalize_path}" "${target_move}"
  timelog "Done with ${target_move}" "${target_move}"


  # move apex lst
  [[ -f "apex_files_${version}.lst" ]] && mv "apex_files_${version}.lst" "${target_finalize_path}"
  [[ -f "remove_files_${version}.lst" ]] && mv "remove_files_${version}.lst" "${target_finalize_path}"

  # move rest files
  depth=1
  if [[ ${PROJECT_MODE} == "FLEX" ]]; then
    depth=2
  fi

  if [[ -d rest ]]; then
    for restfile in $(find rest -maxdepth ${depth} -mindepth ${depth} -type f)
    do
      mv "${restfile}" "${target_finalize_path}"
    done
  fi

  # loop through schemas
  for schema in "${DBFOLDERS[@]}"
  do
    db_install_file="${mode}_${schema}_${version}.sql"

    if [[ -f "db/${schema}/${db_install_file}" ]]; then
      [[ -d "${target_finalize_path}/db/${schema}" ]] || mkdir -p "${target_finalize_path}/db/${schema}"
      mv "db/${schema}/${db_install_file}"* "${target_finalize_path}/db/${schema}"
    fi
  done

  # write Info to markdown-table
  deployed_at=`date +"%Y-%m-%d %T"`
  deployed_by=$(whoami)

  versionmd=`printf '%-10s' "V${version}"`
  deployed_at=`printf '%-19s' "$deployed_at"`
  deployed_by=`printf '%-11s' "$deployed_by"`
  result=`printf '%-11s' "$target_move"`

  echo "| $versionmd | $deployed_at | $deployed_by |  $result " >> "${basepath}/version.md"

  finallog=$(basename "${full_log_file}")


  if [[ $target_move == "success" ]]; then
    post_message_to_teams "Release ${version}" "4CCC3B" "Release ${version} has been successfully applied to stage: <b>${STAGE}</b>."
    process_logs ${target_move} "${target_relative_path}/${finallog}";

    # commit if stage != develop or build and current branch is main or master
    if [[ -d ".git" ]]; then
      if [[ ${STAGE} != "develop" && ${STAGE} != "build" ]]; then
        if [[ ${this_branch} == "main" || ${this_branch} == "master" ]]; then
          echo_success "Adding all changes to this repo"
          git add --all
          git commit -m "${version}" --quiet

          if [[ -n "$(git remote)" ]]; then
            git push --quiet
          fi

          if [[ $(git tag -l "$version") ]]; then
            echo_success "Tag $version already exists, nothing to do"
          else
            echo_success "Writing tag $version to repo"
            git tag "${version}"

            if [[ -n "$(git remote)" ]]; then
              git push --quiet
            fi
          fi

        fi
      fi
    fi
    exit 0
  else
    redolog=$(basename "${full_log_file}")

    # this is only usefull when at least on installation file has been executed
    if [[ ${AT_LEAST_ON_INSTALLFILE_STARTED} == "YES" ]]; then
      # failure
      echo_debug "You can either copy the broken patch into the current directory and restart "
      echo_debug "the patch after the respective problem has been fixed by using the redolog param"
      echo_debug "---"
      echo_debug "${WHITE}cp ${target_relative_path}/${mode}_${version}.tar.gz .${NC}"
      echo_debug "${WHITE}$0 --${mode} --version ${version} --redolog ${target_relative_path}/${redolog}${NC}"
      echo_debug "---"
      echo_debug "Or create a new fixed release and restart the deployment of the patch. In both cases you have the"
      echo_debug "possibility to specifiy the log file ${WHITE}${target_relative_path}/${log_file}${NC}"
      echo_debug "as redolog parameter. This will not repeat the steps that have already been successfully executed."
    fi

    process_logs ${target_move} "${target_relative_path}/${finallog}";
    exit 1
  fi
}

function ask_step() {
  local step=${1}
  read -r -p "$(echo -e "${BWHITE}Step:${NC} - ${step} - proceed (y/n) ? ") " -n 1
  echo    # (optional) move to a new line
  if [[ ! $REPLY =~ ^[Yy]$ ]]
  then
      [[ "$0" = "$BASH_SOURCE" ]] && exit 1 || return 1 # handle exits from shell or function but don't exit interactive shell
  fi
}

#################################################################################################
function notify() {
    [[ ${1} = 0 ]] || echo ❌ EXIT "${1}"
    # you can notify some external services here,
    # ie. Slack webhook, Github commit/PR etc.
    if [[ ${1} -gt 2 ]]; then
      if [[ "${runfile}" != "" ]]; then
        timelog "ERROR when executing ${runfile}" "${failure}"
      else
        timelog "ERROR in last statement" "${failure}"
      fi

      manage_result "failure"
    fi

}

trap '(exit 130)' INT
trap '(exit 143)' TERM
trap 'rc=$?; notify $rc; exit $rc' EXIT

# validate params this script was called with
check_params "$@"
validate_init_mode

# validate and check existence of vars defined in apply.env and build.env
check_vars

# print some global vars to output
print_info

[[ ${stepwise_option} == "NO" ]] || ask_step "Validate deplyoment file"
# preparation and validation
extract_patchfile
validate_schema_install_files
validate_dbflow_version
validate_rest_compile_copy
read_db_pass
validate_connections
if ! validate_apex_import_targets; then
  timelog "APEX preflight failed; deployment artifacts retained. See ${full_log_file}" "${failure}"
  exit 2
fi
prepare_redo
prepare_excludes

[[ ${stepwise_option} == "NO" ]] || ask_step "Remove dropped files"
# files to be removed
remove_dropped_files

[[ ${stepwise_option} == "NO" ]] || ask_step "Set APPs or RESTmodules offline"
# now disable all, so that during build noone can do anything
set_apps_unavailable
set_rest_publish_state "NOT_PUBLISHED"

# when in init mode, schema objects are only dropped when explicitly allowed
clear_db_schemas_on_init

[[ ${stepwise_option} == "NO" ]] || ask_step "exec global PRE hooks"
# execute pre hooks in root folder
execute_global_hook_scripts ".hooks/pre"
execute_global_hook_scripts ".hooks/pre/${mode}"

# install product
[[ ${stepwise_option} == "NO" ]] || ask_step "Install db schema(s)"
install_db_schemas

[[ ${stepwise_option} == "NO" ]] || ask_step "Install APP(s)"
install_apps

[[ ${stepwise_option} == "NO" ]] || ask_step "Install RESTmodule(s)"
install_rest

[[ ${stepwise_option} == "NO" ]] || ask_step "exec global POST hooks"
# execute post hooks in root folder
execute_global_hook_scripts ".hooks/post"
execute_global_hook_scripts ".hooks/post/${mode}"

[[ ${stepwise_option} == "NO" ]] || ask_step "Process changelogs"
# take care of changelog
process_changelog

# and release notes
process_release_notes

[[ ${stepwise_option} == "NO" ]] || ask_step "Set Apps or RESTmodules online"
# now enable all,
set_apps_available
set_rest_publish_state "PUBLISHED"

[[ ${stepwise_option} == "NO" ]] || ask_step "Cleaning Artefacts"
# final works
manage_result "success"
