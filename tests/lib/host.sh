#!/usr/bin/env bash
# The host run of the Docker test harness (#79, decided on #76):
# `tests/run.sh --host <selection>` runs the steps of tests/lib/case.sh with
# dbFlow on the host (its shell, its tools, its SQL client) against the
# compose DB and ORDS. On macOS it is the smoke run of the release checklist
# (GLOSSARY.md: Smoke run, Sign-off).
#
# Sourced by tests/run.sh and tests/unit/harness_host.test.sh. Works with
# bash 3.2 too.
#
#   host_missing_tools <case-file>...
#     prints each tool the cases need that is not on the PATH, one per line,
#     in a fixed order: rsync curl jq zip (dbFlow), git, sqlplus (the
#     harness's own SQL: install checks, checks.sql), and sql when a case
#     uses SQLcl
#
#   host_summary <work-root> <sha> <os> <bash> <date> <case>...
#     the summary to paste into the sign-off comment on the release PR:
#     commit, OS, bash, date, and PASS/FAIL/SKIP per step of each case, read
#     from <work-root>/<case>/steps/results.txt (written by case.sh). A case
#     without that file counts as failed. Ends with "Result: PASS" or
#     "Result: FAIL".

HOST_TOOLS="rsync curl jq zip git sqlplus"

host_missing_tools() {
  local tools="${HOST_TOOLS}" file tool
  for file in "$@"; do
    if [[ "$(case_value "${file}" SQLCLI)" == "sql" && " ${tools} " != *" sql "* ]]; then
      tools="${tools} sql"
    fi
  done
  for tool in ${tools}; do
    command -v "${tool}" > /dev/null 2>&1 || echo "${tool}"
  done
}

host_summary() {
  local root=$1 sha=$2 os=$3 bash_version=$4 date=$5
  shift 5
  local name line status id title result failed=0 rows=""
  for name in "$@"; do
    if [[ ! -f "${root}/${name}/steps/results.txt" ]]; then
      rows="${rows}| ${name} | - | no step results | FAIL |"$'\n'
      failed=1
      continue
    fi
    while IFS= read -r line; do
      [[ -n "${line}" ]] || continue
      status=${line%%:*}
      line=${line#*:}
      id=${line%%:*}
      title=${line#*:}
      case "${status}" in
        ok)   result=PASS ;;
        SKIP) result=SKIP; failed=1 ;;
        *)    result=FAIL; failed=1 ;;
      esac
      rows="${rows}| ${name} | ${id} | ${title} | ${result} |"$'\n'
    done < "${root}/${name}/steps/results.txt"
  done

  echo "### Host run: $*"
  echo
  echo "- dbFlow commit: ${sha}"
  echo "- OS: ${os}"
  echo "- bash: ${bash_version}"
  echo "- date: ${date}"
  echo
  echo "| case | step | title | result |"
  echo "|---|---|---|---|"
  printf '%s' "${rows}"
  echo
  if [[ ${failed} -eq 0 ]]; then
    echo "Result: PASS"
  else
    echo "Result: FAIL"
  fi
}
