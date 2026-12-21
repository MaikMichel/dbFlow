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

# rest_install_value <install-output> <key> : the value of the KEY="value"
# (or KEY=value) line the installer prints for apply.env, the last one if it
# prints several; nothing for a commented line, such as the
# "# REST_CLIENT_TOKEN unchanged" of an upgrade
rest_install_value() {
  sed -n -e "s/^$2=\"\(.*\)\"[[:space:]]*\$/\1/p" -e "t" -e "s/^$2=\([^\"[:space:]]*\)[[:space:]]*\$/\1/p" "$1" \
    | tail -n 1
}

# env_file_set <file> <key> <value> : sets KEY="value" in an env file such as
# apply.env: replaces its assignment where it is, else appends it. Rewrites the
# file in place, so it keeps its mode (apply.env: 600). Refuses a value with
# a character that is special inside double quotes (", \, $, `).
env_file_set() {
  local file=$1 key=$2 value=$3 line found=NO content=""
  case "${value}" in
    *\"*|*\\*|*\$*|*\`*) echo "env_file_set: refusing the value of ${key}: it holds \" \\ \$ or \`" >&2; return 1 ;;
  esac
  while IFS= read -r line || [[ -n "${line}" ]]; do
    if [[ "${line}" == "${key}="* ]]; then
      [[ ${found} == "YES" ]] && continue
      line="${key}=\"${value}\""
      found=YES
    fi
    content="${content}${line}
"
  done < "${file}"
  [[ ${found} == "YES" ]] || content="${content}${key}=\"${value}\"
"
  printf '%s' "${content}" > "${file}"
}
