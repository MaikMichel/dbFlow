#!/usr/bin/env bash
# REST helpers of the Docker test harness (#71): the REST cases
# (SINGLE x REST x sqlplus, REST_AUTH oauth or token) install rest_compile,
# check the negative answers, run the utPLSQL suite and upgrade the install.
#
# Sourced by tests/lib/case.sh (in the runner) and tests/unit/harness_rest.test.sh.
# Works with bash 3.2 too, so the unit test runs on a stock macOS shell.

# rest_install_script <auth> : the installer of the case's REST_AUTH, as
# setup.sh copies it to db/_setup/rest_compile/ (GLOSSARY.md: OAuth mode,
# Token-only mode); returns 1 for an unknown auth
rest_install_script() {
  case "$1" in
    oauth) echo "install.sql" ;;
    token) echo "install_no_oauth.sql" ;;
    *) echo "unknown REST_AUTH '$1' (oauth or token)" >&2; return 1 ;;
  esac
}

# rest_base_url <auth> <ords-url> <cdn-url> : the ORDS base URL a REST case's
# client talks to: token-only mode goes through the cdn proxy (nginx, compose
# profile cdn, #67), as on a hosted instance behind a CDN; OAuth mode straight
# to ORDS. Returns 1 for an unknown auth.
rest_base_url() {
  case "$1" in
    token) echo "$3" ;;
    oauth) echo "$2" ;;
    *) echo "unknown REST_AUTH '$1' (oauth or token)" >&2; return 1 ;;
  esac
}

# rest_install_value <install-output> <key> : the value of the KEY="value"
# (or KEY=value) line the rest_compile installer prints for apply.env, the
# last one if it prints several; nothing for a commented line, such as the
# "# REST_CLIENT_TOKEN unchanged" of an upgrade. Parses only the installer's
# output: read an env file with env_file_value.
rest_install_value() {
  sed -n -e "s/^$2=\"\(.*\)\"[[:space:]]*\$/\1/p" -e "t" -e "s/^$2=\([^\"[:space:]]*\)[[:space:]]*\$/\1/p" "$1" \
    | tail -n 1
}

# env_file_value <file> <key> : the value of KEY in an env file such as
# apply.env, with everything docs/adr/0008 allows (quotes, export, indentation,
# a trailing comment). Uses setup.sh's previous_apply_value, which sources the
# file in a subshell, so the value is what dbFlow itself makes of it.
REST_SH_DBFLOW_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
eval "$(sed -n '/^function previous_apply_value()/,/^}/p' "${REST_SH_DBFLOW_DIR}/setup.sh")"
env_file_value() {
  previous_apply_value "$2" "$1"
}

# env_file_set <file> <key> <value> : sets KEY="value" in an env file such as
# apply.env: replaces its assignment where it is (also an indented one or
# "export KEY=", docs/adr/0008), removes any further assignment of KEY, else
# appends it. Rewrites the file in place, so it keeps its mode (apply.env:
# 600). Refuses a value with a newline or a character that is special inside
# double quotes (", \, $, `).
env_file_set() {
  local file=$1 key=$2 value=$3 line found=NO content=""
  local nl='
'
  case "${value}" in
    *\"*|*\\*|*\$*|*\`*) echo "env_file_set: refusing the value of ${key}: it holds \" \\ \$ or \`" >&2; return 1 ;;
    *"${nl}"*) echo "env_file_set: refusing the value of ${key}: it holds a newline" >&2; return 1 ;;
  esac
  while IFS= read -r line || [[ -n "${line}" ]]; do
    if [[ "${line}" =~ ^[[:space:]]*(export[[:space:]]+)?([A-Za-z_][A-Za-z0-9_]*)= && "${BASH_REMATCH[2]}" == "${key}" ]]; then
      [[ ${found} == "YES" ]] && continue
      line="${key}=\"${value}\""
      found=YES
    fi
    content="${content}${line}${nl}"
  done < "${file}"
  [[ ${found} == "YES" ]] || content="${content}${key}=\"${value}\"${nl}"
  printf '%s' "${content}" > "${file}"
}

# rest_env <key> : a value of the instance's apply.env (INSTANCE_DIR of the
# caller: case.sh or the hosted run)
rest_env() {
  env_file_value "${INSTANCE_DIR}/apply.env" "$1"
}

# rest_request <client-token> <payload> <answer> <method> <endpoint> [<header>...] :
# one request to <REST_SQL_URL>/<endpoint>, with the access token of
# REST_BEARER (OAuth mode) and <client-token> in x-dbflow-token ("-" sends no
# token), <payload> as body ("-" sends none); the secret headers go to curl on
# stdin, as apply.sh sends them. The answer goes to <answer>, the HTTP status
# to stdout.
# Like apply.sh (check_rest_urls_allowed and rest_curl in lib.sh) it honours
# REST_ALLOW_HTTP and REST_PROXY of the instance's apply.env: an http://
# REST_SQL_URL is refused before any request (return 1) unless
# REST_ALLOW_HTTP is TRUE, and REST_PROXY goes to curl in the config on stdin
# too, as it may hold credentials. It sends --compressed, as rest_curl does
# (#144).
rest_request() {
  local token=$1 payload=$2 answer=$3 method=$4 endpoint=$5 header url proxy allow
  shift 5
  local data=() nl='
'
  url="$(rest_env REST_SQL_URL)"
  proxy="$(rest_env REST_PROXY)"
  allow="$(rest_env REST_ALLOW_HTTP | tr '[:lower:]' '[:upper:]')"
  if [[ "$(echo "${url}" | tr '[:upper:]' '[:lower:]')" == http://* && "${allow}" != "TRUE" ]]; then
    echo "rest_request: REST_SQL_URL ${url} uses http://, which sends the token unencrypted: set REST_ALLOW_HTTP=TRUE in apply.env to allow it" >&2
    return 1
  fi
  case "${proxy}" in
    *\"*|*\\*|*"${nl}"*) echo "rest_request: refusing REST_PROXY: it holds \" \\ or a newline" >&2; return 1 ;;
  esac
  [[ "${payload}" != "-" ]] && data=(--data-binary "@${payload}")
  {
    [[ -n "${proxy}" ]] && printf 'proxy = "%s"\n' "${proxy}"
    [[ -n "${REST_BEARER:-}" ]] && printf 'header = "Authorization: Bearer %s"\n' "${REST_BEARER}"
    [[ "${token}" != "-" ]] && printf 'header = "x-dbflow-token: %s"\n' "${token}"
    for header in "$@"; do printf 'header = "%s"\n' "${header}"; done
    true
  } | curl -sS --config - --compressed -o "${answer}" -w '%{http_code}' -X "${method}" \
        ${data[@]+"${data[@]}"} "${url}/${endpoint}"
}

# rest_expect_status <label> <expected> <command> [<arg>...] : runs a request
# that prints the HTTP status of the answer (curl -o <body> -w '%{http_code}')
# and passes only if it exits 0 with exactly <expected>: any other answer,
# and a server that cannot be reached, fails. Prints "ok   - <label>: HTTP <code>"
# or "FAIL - <label>: HTTP <code>, expected <expected>"; returns 0 or 1.
rest_expect_status() {
  local label=$1 expected=$2 status rc
  shift 2
  status="$("$@")"
  rc=$?
  if [[ ${rc} -ne 0 ]]; then
    echo "FAIL - ${label}: the request failed (exit ${rc}, HTTP ${status:-none}), expected ${expected}"
    return 1
  fi
  if [[ "${status}" != "${expected}" ]]; then
    echo "FAIL - ${label}: HTTP ${status:-none}, expected ${expected}"
    return 1
  fi
  echo "ok   - ${label}: HTTP ${status}"
}

# rest_expect_message <label> <json-file> <text> : passes only if the
# "message" of the answer in <json-file> holds <text>, so a request rejected
# for another reason than the one under test fails. Prints
# "ok   - <label>: the answer names <text>" or a FAIL line with the answer;
# returns 0 or 1.
rest_expect_message() {
  local label=$1 file=$2 text=$3 message
  message="$(tr -d '\n' < "${file}" 2> /dev/null \
    | sed -n 's/.*"message"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')"
  if [[ -z "${message}" || "${message}" != *"${text}"* ]]; then
    echo "FAIL - ${label}: the answer does not name ${text}: $(cat "${file}" 2> /dev/null || echo "no answer in ${file}")"
    return 1
  fi
  echo "ok   - ${label}: the answer names ${text}"
}

# rest_api_level <json-file> : the api_level of a GET compile answer, nothing
# if it has none
rest_api_level() {
  tr -d '\n' < "$1" | sed -n 's/.*"api_level"[[:space:]]*:[[:space:]]*\([0-9][0-9]*\).*/\1/p'
}

# rest_pks_api_level <rest_compile.pks> : the c_api_level the package spec
# declares, the level an installation of this dbFlow must report
rest_pks_api_level() {
  sed -n 's/^[[:space:]]*c_api_level[[:space:]].*:=[[:space:]]*\([0-9][0-9]*\)[[:space:]]*;.*/\1/p' "$1" | head -n 1
}

# utplsql_passed <log> : 0 if the utPLSQL run in <log> ran tests and none
# failed or errored; prints the summary line, or that there is none
utplsql_passed() {
  local summary tests failed errored
  summary="$(grep -E '^[0-9]+ tests?, [0-9]+ failed, [0-9]+ errored' "$1" | tail -n 1)"
  if [[ -z "${summary}" ]]; then
    echo "utPLSQL: no summary line in $1, the suite did not run"
    return 1
  fi
  echo "utPLSQL: ${summary}"
  tests="$(echo "${summary}" | sed 's/^\([0-9]*\) test.*/\1/')"
  failed="$(echo "${summary}" | sed 's/.*, \([0-9]*\) failed.*/\1/')"
  errored="$(echo "${summary}" | sed 's/.*, \([0-9]*\) errored.*/\1/')"
  [[ ${tests} -gt 0 && ${failed} -eq 0 && ${errored} -eq 0 ]]
}

# rest_json_field <json-file> <key> : the value of a top-level string, number,
# boolean or null field of a rest_compile answer ("null" for null), nothing if
# the answer has no such field or there is no answer. No jq needed, so it
# works on a stock macOS too (the hosted run).
rest_json_field() {
  tr -d '\n' < "$1" 2> /dev/null \
    | sed -n -e "s/.*\"$2\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p" -e "t" \
             -e "s/.*\"$2\"[[:space:]]*:[[:space:]]*\([-0-9.a-z][-0-9.a-z]*\).*/\1/p"
}

# The underscore canary (#67): a CDN such as Akamai drops request headers with
# an underscore, nginx too with underscores_in_headers off. The canary sends
# POST compile twice, once with only the legacy file_name header and once with
# only file-name, and rest_compile echoes the name it got in file_name.
REST_CANARY_FILE="harness_canary.sql"

# rest_canary_verdict <status> <answer> <status> <answer> <file-name> : the
# canary passes when both requests got HTTP 200 with success:true, the one
# with the legacy file_name header echoes file_name null (the header did not
# arrive) and the one with file-name echoes <file-name>. Prints an ok or FAIL
# line per request; returns 0 or 1.
rest_canary_verdict() {
  local u_status=$1 u_answer=$2 h_status=$3 h_answer=$4 name=$5 echoed failed=0
  if [[ "${u_status}" != "200" || "$(rest_json_field "${u_answer}" success)" != "true" ]]; then
    echo "FAIL - POST compile with the legacy file_name header: HTTP ${u_status:-none}, expected 200 with success:true: $(cat "${u_answer}" 2> /dev/null || echo "no answer")"
    failed=1
  else
    echoed="$(rest_json_field "${u_answer}" file_name)"
    if [[ "${echoed}" == "null" || -z "${echoed}" ]]; then
      echo "ok   - the legacy file_name header did not arrive (file_name null)"
    else
      echo "FAIL - the legacy file_name header arrived (file_name ${echoed}): the proxy keeps headers with underscores"
      failed=1
    fi
  fi
  if [[ "${h_status}" != "200" || "$(rest_json_field "${h_answer}" success)" != "true" ]]; then
    echo "FAIL - POST compile with the file-name header: HTTP ${h_status:-none}, expected 200 with success:true: $(cat "${h_answer}" 2> /dev/null || echo "no answer")"
    failed=1
  else
    echoed="$(rest_json_field "${h_answer}" file_name)"
    if [[ "${echoed}" == "${name}" ]]; then
      echo "ok   - the file-name header arrived (file_name ${echoed})"
    else
      echo "FAIL - the file-name header did not arrive (file_name ${echoed:-none}, expected ${name})"
      failed=1
    fi
  fi
  return "${failed}"
}

# rest_canary_request <dir> <client-token> <answer> <name-header> [<header>...] :
# one request of the canary: POST compile of a harmless "begin null; end;"
# (written to <dir>/canary.sql) with Content-Type: text/plain and the header
# <name-header>: harness_canary.sql (file_name or file-name), plus <header>s.
# The hosted run's user-agent probe sends it too. Prints the HTTP status.
rest_canary_request() {
  local dir=$1 token=$2 answer=$3 name=$4
  shift 4
  mkdir -p "${dir}" || return 1
  printf 'begin null; end;\n/\n' > "${dir}/canary.sql"
  rest_request "${token}" "${dir}/canary.sql" "${answer}" POST compile \
    "Content-Type: text/plain" "${name}: ${REST_CANARY_FILE}" "$@"
}

# rest_canary <answers-dir> <client-token> [<header>...] : the underscore
# canary against the REST_SQL_URL of the instance's apply.env (with
# REST_BEARER in OAuth mode): rest_canary_request once with file_name and once
# with file-name, both with the <header>s (the hosted run adds the browser
# headers); the answers go to <answers-dir>/canary-{underscore,hyphen}.json.
# Prints and returns what rest_canary_verdict decides.
rest_canary() {
  local dir=$1 token=$2 u_status h_status
  shift 2
  echo "--- POST compile with only the legacy header file_name: ${REST_CANARY_FILE}"
  u_status="$(rest_canary_request "${dir}" "${token}" "${dir}/canary-underscore.json" file_name "$@")"
  echo "--- POST compile with only the header file-name: ${REST_CANARY_FILE}"
  h_status="$(rest_canary_request "${dir}" "${token}" "${dir}/canary-hyphen.json" file-name "$@")"
  rest_canary_verdict "${u_status}" "${dir}/canary-underscore.json" \
    "${h_status}" "${dir}/canary-hyphen.json" "${REST_CANARY_FILE}"
}
