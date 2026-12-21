#!/usr/bin/env bash
# Checks on a dbFlow apply log for the Docker test harness (#65). Sourced by
# tests/lib/case.sh and tests/unit/harness_deploy_log.test.sh; works with
# bash 3.2 too.
#
# apply.sh logs every file it runs as ">>> db/<schema folder>/<path>" and every
# file it leaves out of a patch's tables/ as "... skipped <file name>".
#
#   deploy_log_error_file <log> <regex>
#     prints the file that raised the first line matching <regex>: the last
#     file started before it (nothing, if there is no such line or file)
#
#   deploy_log_check <log> <expect-file>
#     checks the facts of <expect-file> (a fixture's patch_log.expect), one
#     per line, paths relative to the schema folder; blank lines and # comments
#     are ignored:
#       skipped <path>          logged as skipped and never run
#       before  <path> <path>   both run, the first one before the second
#       absent  <path>          never run
#     Prints "ok   - <fact>" or "FAIL - <fact>" per fact and returns 1 if one
#     failed, the log is missing or a fact is unknown.
#
#   deploy_log_clearing_error <log>
#     prints the first ORA- code (e.g. ORA-24005) raised while apply.sh
#     cleared the schema whose clearing failed (CLEAR_SCHEMA_ON_INIT=YES,
#     lib/drop_all.sql): the first one after the last "DROPPING ALL OBJECTS
#     on schema" line before "ERROR when clearing schema". Nothing, if the
#     clearing did not fail or raised no ORA- error.

deploy_log_error_file() {
  awk -v re="$2" '
    /^>>> / { file = substr($0, 5) }
    $0 ~ re { print file; exit }' "$1"
}

deploy_log_clearing_error() {
  awk '
    /DROPPING ALL OBJECTS on schema/ { code = ""; next }
    /ERROR when clearing schema/     { if (code != "") print code; exit }
    code == "" && match($0, /ORA-[0-9]+/) { code = substr($0, RSTART, RLENGTH) }' "$1"
}

# deploy_log_run_line <log> <path> : the line number of the first time the
# file <path> (relative to the schema folder) was run, or nothing
deploy_log_run_line() {
  awk -v path="$2" '
    /^>>> / {
      file = substr($0, 5)
      if (length(file) > length(path) && substr(file, length(file) - length(path)) == "/" path) { print NR; exit }
    }' "$1"
}

deploy_log_check() {
  local log=$1 expect=$2 fact path other first second ok rc=0 name
  [[ -f "${log}" ]] || { echo "deploy_log_check: no log ${log}"; return 1; }
  while read -r fact path other; do
    [[ -z "${fact}" || ${fact} == \#* ]] && continue
    ok=NO
    case "${fact}" in
      skipped)
        name="$(basename "${path}")"
        if grep -qxF -- "... skipped ${name}" "${log}" && [[ -z "$(deploy_log_run_line "${log}" "${path}")" ]]; then
          ok=YES
        fi
        ;;
      before)
        first="$(deploy_log_run_line "${log}" "${path}")"
        second="$(deploy_log_run_line "${log}" "${other}")"
        if [[ -n "${first}" && -n "${second}" && ${first} -lt ${second} ]]; then ok=YES; fi
        ;;
      absent)
        [[ -z "$(deploy_log_run_line "${log}" "${path}")" ]] && ok=YES
        ;;
      *)
        echo "deploy_log_check: unknown fact '${fact}' in ${expect} (skipped, before or absent)"
        return 1
        ;;
    esac
    if [[ ${ok} == "YES" ]]; then
      echo "ok   - ${fact} ${path}${other:+ ${other}}"
    else
      echo "FAIL - ${fact} ${path}${other:+ ${other}}"
      rc=1
    fi
  done < "${expect}"
  return "${rc}"
}
