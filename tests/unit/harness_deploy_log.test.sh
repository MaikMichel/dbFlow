#!/usr/bin/env bash
# Unit tests for the deploy log checks of the Docker test harness (#65),
# tests/lib/deploy_log.sh: which file raised an error, and whether an apply
# log shows the facts a fixture version expects of its patch
# (tests/fixtures/<v>/patch_log.expect). Reads small sample logs.
# No database and no Docker needed.
#
#   bash tests/unit/harness_deploy_log.test.sh

DBFLOW_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/harness_deploy_log.XXXXXX")"
trap 'rm -rf "${WORK}"' EXIT

# shellcheck source=../lib/deploy_log.sh
source "${DBFLOW_DIR}/tests/lib/deploy_log.sh"

failures=0
passes=0

pass() { passes=$((passes + 1)); echo "ok   - $1"; }
fail() { failures=$((failures + 1)); echo "FAIL - $1"; if [[ -n "${2:-}" ]]; then echo "       $2"; fi; }

assert_eq() {
  local name=$1 expected=$2 actual=$3
  if [[ "${expected}" == "${actual}" ]]; then pass "${name}"; else fail "${name}" "expected '${expected}', got '${actual}'"; fi
}

#########################################
# deploy_log_error_file <log> <regex>
#########################################

cat > "${WORK}/init.log" <<'EOF'
Installing sequences ...
>>> db/p_data/sequences/item_seq.sql
Sequence created.
<<< db/p_data/sequences/item_seq.sql
Installing tables ...
>>> db/p_data/tables/t_item.sql
create table t_item (
             *
ERROR at line 1:
ORA-00955: name is already used by an existing object
>>> db/p_data/tables/t_tag.sql
ORA-00955: name is already used by an existing object
EOF

assert_eq "the file of the first error is the last one started before it" \
  "db/p_data/tables/t_item.sql" "$(deploy_log_error_file "${WORK}/init.log" 'ORA-00955')"

cat > "${WORK}/other.log" <<'EOF'
>>> db/p_data/sequences/item_seq.sql
ORA-00955: name is already used by an existing object
>>> db/p_data/tables/t_item.sql
ORA-00955: name is already used by an existing object
EOF
assert_eq "an earlier error from another file names that file" \
  "db/p_data/sequences/item_seq.sql" "$(deploy_log_error_file "${WORK}/other.log" 'ORA-00955')"

printf 'ORA-00955: before any file\n' > "${WORK}/nofile.log"
assert_eq "an error before any file names none" "" "$(deploy_log_error_file "${WORK}/nofile.log" 'ORA-00955')"
assert_eq "no such error names none" "" "$(deploy_log_error_file "${WORK}/init.log" 'ORA-01430')"

#########################################
# deploy_log_check <log> <expect-file>
#########################################

cat > "${WORK}/patch_log.expect" <<'EOF'
# facts of the sample patch
skipped tables/t_item.sql

before  tables/tables_ddl/t_item.1.sql tables/tables_ddl/t_item.2.sql
absent  tables/tables_ddl/t_tag.1.sql
EOF

cat > "${WORK}/patch.log" <<'EOF'
Installing tables ...

... skipped t_item.sql
>>> db/p_data/tables/t_tag.sql
<<< db/p_data/tables/t_tag.sql
>>> db/p_data/tables/tables_ddl/t_item.1.sql
<<< db/p_data/tables/tables_ddl/t_item.1.sql
>>> db/p_data/tables/tables_ddl/t_item.2.sql
<<< db/p_data/tables/tables_ddl/t_item.2.sql
EOF

# check <name> <expected-rc> <log> : runs deploy_log_check with the sample
# facts; sets $out
check() {
  out="$(deploy_log_check "$3" "${WORK}/patch_log.expect" 2>&1)"
  assert_eq "$1" "$2" "$?"
}

check "a log showing every fact passes" 0 "${WORK}/patch.log"
assert_eq "it prints one line per fact" \
  "ok   - skipped tables/t_item.sql|ok   - before tables/tables_ddl/t_item.1.sql tables/tables_ddl/t_item.2.sql|ok   - absent tables/tables_ddl/t_tag.1.sql" \
  "$(echo "${out}" | tr '\n' '|' | sed 's/|$//')"

sed '/skipped t_item.sql/d' "${WORK}/patch.log" > "${WORK}/bad.log"
check "skipped: no skip line fails" 1 "${WORK}/bad.log"
[[ "${out}" == *"FAIL - skipped tables/t_item.sql"* ]] && pass "the failure names the fact" || fail "the failure names the fact" "${out}"

{ cat "${WORK}/patch.log"; echo ">>> db/p_data/tables/t_item.sql"; } > "${WORK}/bad.log"
check "skipped: the file run after all fails" 1 "${WORK}/bad.log"

awk '/t_item\.1\.sql/ { held = held $0 "\n"; next } { print } END { printf "%s", held }' "${WORK}/patch.log" > "${WORK}/bad.log"
check "before: the first file run after the second fails" 1 "${WORK}/bad.log"
[[ "${out}" == *"FAIL - before tables/tables_ddl/t_item.1.sql tables/tables_ddl/t_item.2.sql"* ]] \
  && pass "the failure names the order" || fail "the failure names the order" "${out}"

grep -v 't_item\.2\.sql' "${WORK}/patch.log" > "${WORK}/bad.log"
check "before: the second file not run fails" 1 "${WORK}/bad.log"

{ cat "${WORK}/patch.log"; echo ">>> db/p_data/tables/tables_ddl/t_tag.1.sql"; } > "${WORK}/bad.log"
check "absent: the file run fails" 1 "${WORK}/bad.log"

sed 's|db/p_data/tables/tables_ddl/t_item.1.sql|db/p_data/tables/tables_ddl/x_t_item.1.sql|' "${WORK}/patch.log" > "${WORK}/bad.log"
check "a path matches whole folder names only" 1 "${WORK}/bad.log"

printf 'unknown tables/t_item.sql\n' > "${WORK}/patch_log.expect"
check "an unknown fact is an error" 1 "${WORK}/patch.log"
[[ "${out}" == *"unknown"* ]] && pass "the error names it" || fail "the error names it" "${out}"

out="$(deploy_log_check "${WORK}/none.log" "${WORK}/patch_log.expect" 2>&1)"
assert_eq "a missing log is an error" "1" "$?"

#########################################
# deploy_log_clearing_error <log>
#########################################

# apply.sh's output of an init with CLEAR_SCHEMA_ON_INIT=YES that stops in
# schema clearing (lib/drop_all.sql), here with the colours of a terminal
esc="$(printf '\033')"
cat > "${WORK}/clearing.log" <<EOF
${esc}[0;37m2026-12-21 10:00:00${esc}[0m: INIT - Mode, Schemas will be cleared because CLEAR_SCHEMA_ON_INIT=YES
${esc}[0;37m2026-12-21 10:00:00${esc}[0m: DROPPING ALL OBJECTS on schema t_rest_token
dropping jobs
.. 0 jobs(s) dropped
dropping objects
declare
*
ERROR at line 1:
ORA-24005: Inappropriate utilities used to perform DDL on AQ table T_REST_TOKEN.HARNESS_QT
ORA-06512: at line 47
${esc}[0;31m2026-12-21 10:00:01${esc}[0m: ERROR when clearing schema t_rest_token, see the output above
EOF
assert_eq "the first error of the failed schema clearing" \
  "ORA-24005" "$(deploy_log_clearing_error "${WORK}/clearing.log")"

{ printf 'ORA-00955: name is already used\n'; cat "${WORK}/clearing.log"; } > "${WORK}/clearing_after.log"
assert_eq "an error before the clearing does not count" \
  "ORA-24005" "$(deploy_log_clearing_error "${WORK}/clearing_after.log")"

grep -v 'ERROR when clearing schema' "${WORK}/clearing.log" > "${WORK}/clearing_ok.log"
assert_eq "an error in a clearing that did not fail names none" \
  "" "$(deploy_log_clearing_error "${WORK}/clearing_ok.log")"

grep -v '^ORA-' "${WORK}/clearing.log" > "${WORK}/clearing_noora.log"
assert_eq "a failed clearing without an ORA- line names none" \
  "" "$(deploy_log_clearing_error "${WORK}/clearing_noora.log")"

{ printf 'DROPPING ALL OBJECTS on schema x\nPROMPT done\n'; cat "${WORK}/clearing.log"; } > "${WORK}/clearing_two.log"
assert_eq "with two schemas, the error of the failed one" \
  "ORA-24005" "$(deploy_log_clearing_error "${WORK}/clearing_two.log")"

assert_eq "a missing log names none" "" "$(deploy_log_clearing_error "${WORK}/none.log" 2> /dev/null)"

#########################################
echo
echo "${passes} passed, ${failures} failed"
[[ ${failures} -eq 0 ]]
