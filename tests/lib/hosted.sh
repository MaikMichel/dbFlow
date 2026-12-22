#!/usr/bin/env bash
# Helpers of the hosted run (#67; GLOSSARY.md: Hosted run),
# tests/manual/hosted-rest.sh: the case file, the run's folder and the client
# token in it, the instance host, the dbFlow and APEX
# versions, checks.sql made runnable through REST, and the summary that goes
# into the release checklist (the Sign-off on the release PR, #76).
#
# Sourced by tests/manual/hosted-rest.sh and tests/unit/harness_hosted.test.sh.
# Works with bash 3.2 too: the hosted run starts on the maintainer's machine.

# The case file of the hosted run (tests/manual/hosted.env.example) is read,
# never sourced, so no shell code in it runs (docs/adr/0008). Its lines are
# blank, comments, or [export ]KEY=value with an optional trailing comment,
# the value unquoted (no whitespace and none of " ' $ ` \ ; & | < > ( )),
# 'single quoted' or "double quoted" (none of $ ` \): a plain value, as
# nothing is expanded.
HOSTED_CASE_UNQUOTED='[^[:space:]"'"'"'$`\;&|<>()]*'
HOSTED_CASE_SINGLE="'[^']*'"
HOSTED_CASE_DOUBLE='"[^"$`\]*"'
HOSTED_CASE_LINE_RE='^[[:space:]]*(export[[:space:]]+)?([A-Za-z_][A-Za-z0-9_]*)=('"${HOSTED_CASE_UNQUOTED}|${HOSTED_CASE_SINGLE}|${HOSTED_CASE_DOUBLE}"')([[:space:]]+#.*)?[[:space:]]*$'
HOSTED_CASE_BLANK_RE='^[[:space:]]*(#.*)?$'

# hosted_case_check <file> : 0 when every line of the case file is allowed;
# else prints "<file>:<nr>: <line>" for each other line to stderr, returns 1
hosted_case_check() {
  local file=$1 line nr=0 bad=0
  while IFS= read -r line || [[ -n "${line}" ]]; do
    nr=$((nr + 1))
    [[ "${line}" =~ ${HOSTED_CASE_BLANK_RE} || "${line}" =~ ${HOSTED_CASE_LINE_RE} ]] && continue
    echo "${file}:${nr}: ${line}" >&2
    bad=1
  done < "${file}"
  return "${bad}"
}

# hosted_case_value <file> <key> : the value of KEY in a case file that passed
# hosted_case_check, its quotes removed; the last assignment wins, as when
# sourced. Nothing if KEY is not set.
hosted_case_value() {
  local file=$1 key=$2 line value=""
  while IFS= read -r line || [[ -n "${line}" ]]; do
    [[ "${line}" =~ ${HOSTED_CASE_LINE_RE} && "${BASH_REMATCH[2]}" == "${key}" ]] || continue
    value=${BASH_REMATCH[3]}
    case "${value}" in
      \"*\"|\'*\') value=${value:1:${#value}-2} ;;
    esac
  done < "${file}"
  printf '%s' "${value}"
}

# hosted_work_check <dir> : 0 when <dir> may be the run's folder: it does not
# exist yet or is an empty folder (the run never deletes anything), and it is
# not inside a git repository, as it will hold the client token. Else says
# why on stderr and returns 1.
hosted_work_check() {
  local dir=$1 parent
  if [[ -e "${dir}" && ! -d "${dir}" ]]; then
    echo "HOSTED_WORK ${dir} is no folder" >&2
    return 1
  fi
  if [[ -d "${dir}" && -n "$(ls -A "${dir}")" ]]; then
    echo "HOSTED_WORK ${dir} is not empty: the run only uses a new or an empty folder, and never deletes one" >&2
    return 1
  fi
  parent=${dir}
  while [[ ! -d "${parent}" ]]; do parent="$(dirname "${parent}")"; done
  if [[ "$(git -C "${parent}" rev-parse --is-inside-work-tree 2> /dev/null)" == "true" \
     || "$(git -C "${parent}" rev-parse --is-inside-git-dir 2> /dev/null)" == "true" ]]; then
    echo "HOSTED_WORK ${dir} is inside a git repository: the run's folder holds the client token, keep it out of git" >&2
    return 1
  fi
}

# hosted_remove_token <file>... : removes every assignment of
# REST_CLIENT_TOKEN from these env files (apply.env), in place, so they keep
# their mode; skips a file that does not exist
hosted_remove_token() {
  local file content
  for file in "$@"; do
    [[ -f "${file}" ]] || continue
    content="$(grep -Ev '^[[:space:]]*(export[[:space:]]+)?REST_CLIENT_TOKEN=' "${file}")"
    printf '%s\n' "${content}" > "${file}"
  done
}

# hosted_files_holding <text> <dir> : the files below <dir> that hold <text>,
# sorted, one per line
hosted_files_holding() {
  grep -rlF -e "$1" -- "$2" 2> /dev/null | LC_ALL=C sort
}

# hosted_host <url> : the host (with port, if any) of a URL
hosted_host() {
  echo "$1" | sed -e 's|^[A-Za-z][A-Za-z0-9+.-]*://||' -e 's|/.*||'
}

# hosted_dbflow_version <CHANGELOG.md> : the version of the newest heading,
# "4.0.0" for "## [4.0.0 - unreleased]"
hosted_dbflow_version() {
  sed -n 's/^## \[\([^] ]*\).*/\1/p' "$1" | head -n 1
}

# hosted_browser_headers <lib.sh> : the browser headers rest_curl in lib.sh
# sends with every request of apply.sh, one "name: value" per line
hosted_browser_headers() {
  sed -n '/^function rest_curl()/,/^}/p' "$1" \
    | sed -n '/browser_args=(/,/^  )$/p' \
    | sed -n 's/^[[:space:]]*--header "\(.*\)"[[:space:]]*$/\1/p'
}

# hosted_load_browser_headers <lib.sh> : sets the array HOSTED_BROWSER_HEADERS
# to the browser headers of hosted_browser_headers, one header an element, to
# pass on as ${HOSTED_BROWSER_HEADERS[@]+"${HOSTED_BROWSER_HEADERS[@]}"}
hosted_load_browser_headers() {
  local header
  HOSTED_BROWSER_HEADERS=()
  while IFS= read -r header; do
    [[ -n "${header}" ]] && HOSTED_BROWSER_HEADERS+=("${header}")
  done <<EOF
$(hosted_browser_headers "$1")
EOF
}

# The APEX version probe: rest_compile returns no dbms_output, so the block
# raises the version as its error, which comes back in the answer's message.
# It leaves nothing behind; the request log records it as a failed compile.
HOSTED_APEX_PROBE="declare
  l_version varchar2(100);
begin
  select version_no into l_version from apex_release;
  raise_application_error(-20999, 'DBFLOW_APEX_VERSION=' || l_version);
end;
/"

# hosted_apex_version_of <json-file> : the APEX version in the answer of the
# probe, nothing if the answer has none
hosted_apex_version_of() {
  tr -d '\n' < "$1" 2> /dev/null | sed -n 's/.*DBFLOW_APEX_VERSION=\([0-9][0-9.]*[0-9]\).*/\1/p'
}

# hosted_checks_script <checks.sql> <data> <logic> <app> <app-id> <workspace> :
# a fixture version's checks.sql, ready for POST compile: rest_compile skips
# SQL*Plus commands (set, define, whenever) but has no substitution
# variables, so &1-&5 and the names their define lines give them are replaced
# by the arguments here, and the final exit (which rest_compile would run as
# a statement) is left out. A failed check raises ORA-20001, which comes back
# as success:false (ADR 0004).
hosted_checks_script() {
  local file=$1
  shift
  awk -v a1="$1" -v a2="$2" -v a3="$3" -v a4="$4" -v a5="$5" '
    BEGIN { arg[1] = a1; arg[2] = a2; arg[3] = a3; arg[4] = a4; arg[5] = a5 }
    # define <name> = '"'"'&<n>'"'"'
    tolower($1) == "define" && match($0, /&[1-5]/) {
      val[tolower($2)] = arg[substr($0, RSTART + 1, 1)]
    }
    { lines[++n] = $0 }
    END {
      for (i = 1; i <= n; i++) {
        line = lines[i]
        if (line ~ /^[ \t]*[Ee][Xx][Ii][Tt][ \t]*;?[ \t]*$/) continue
        out = ""
        while (match(line, /&[A-Za-z0-9_]+\.?/)) {
          name = substr(line, RSTART + 1, RLENGTH - 1)
          sub(/\.$/, "", name)
          key = tolower(name)
          if (key ~ /^[1-5]$/) rep = arg[key + 0]
          else if (key in val) rep = val[key]
          else rep = substr(line, RSTART, RLENGTH)
          out = out substr(line, 1, RSTART - 1) rep
          line = substr(line, RSTART + RLENGTH)
        }
        print out line
      }
    }' "${file}"
}

# hosted_summary <results> <sha> <host> <apex> <date> <dbflow-version> : the
# summary for the release checklist. <results> has one line per check,
# "<judged|info>|<pass|fail>|<label>": only judged checks (test_endpoints.sh
# and steps 1-5 with checks.sql) decide the result, the canary and the
# user-agent probe are reported as informational (#76). Returns 0 when every
# judged check passed and there was one, else 1.
hosted_summary() {
  local results=$1 sha=$2 host=$3 apex=$4 date=$5 version=$6 kind verdict label failed=0 judged=0
  echo "## Hosted run (REST, token-only)"
  echo
  echo "    commit:   ${sha}"
  echo "    instance: ${host}"
  echo "    APEX:     ${apex:-unknown}"
  echo "    date:     ${date}"
  echo "    dbFlow:   ${version}"
  echo
  while IFS='|' read -r kind verdict label; do
    [[ -n "${kind}" ]] || continue
    if [[ "${kind}" == "judged" ]]; then
      judged=1
      if [[ "${verdict}" == "pass" ]]; then
        echo "- [x] PASS ${label}"
      else
        echo "- [ ] FAIL ${label}"
        failed=1
      fi
    else
      echo "- INFO (not judged) ${label}"
    fi
  done < "${results}"
  [[ ${judged} -eq 1 ]] || failed=1
  echo
  if [[ ${failed} -eq 0 ]]; then
    echo "result: PASS"
  else
    echo "result: FAIL"
  fi
  return "${failed}"
}
