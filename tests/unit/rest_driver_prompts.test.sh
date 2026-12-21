#!/usr/bin/env bash
# Unit tests for the prompts of a REST driver file (#71): a driver file, such
# as the patch file build.sh writes per schema, calls its files with @@ and
# names each with a prompt (">>> db/<schema>/<path>", "... skipped <file>").
# SQL*Plus prints those prompts into the apply log. In REST mode apply.sh
# walks the driver file itself and sends only the called files, so it prints
# the prompts itself (rest_driver_prompt), and the REST apply log shows the
# same lines as the SQLNET one.
# No database needed: the function is taken from apply.sh.
#
#   bash tests/unit/rest_driver_prompts.test.sh

DBFLOW_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT

failures=0
passes=0

pass() { passes=$((passes + 1)); echo "ok   - $1"; }
fail() { failures=$((failures + 1)); echo "FAIL - $1"; if [[ -n "${2:-}" ]]; then echo "       $2"; fi; }

assert_eq() {
  local name=$1 expected=$2 actual=$3
  if [[ "${expected}" == "${actual}" ]]; then pass "${name}"; else fail "${name}" "expected '${expected}', got '${actual}'"; fi
}

# apply.sh runs a deployment when sourced, so only the function is loaded
FUNCS="${WORK}/rest_driver_prompt.sh"
awk '/^function rest_driver_prompt\(\)/ { on = 1 }
     on { print }
     on && /^}/ { exit }' "${DBFLOW_DIR}/apply.sh" > "${FUNCS}"
# shellcheck source=/dev/null
source "${FUNCS}"
if ! declare -F rest_driver_prompt > /dev/null; then
  echo "FAIL - could not load rest_driver_prompt from apply.sh"
  exit 1
fi

# the prompts of a driver file, as rest_driver_prompt prints them
prompts_of() {
  local line
  while IFS= read -r line; do
    rest_driver_prompt "${line}"
  done
}

actual="$(prompts_of <<'EOF'
Prompt Installing tables ...
Prompt ... skipped t_item.sql
Prompt >>> db/t_rest/tables/tables_ddl/t_item.1.sql
@@tables/tables_ddl/t_item.1.sql
Prompt <<< db/t_rest/tables/tables_ddl/t_item.1.sql
PROMPT
  prompt   indented, lower case
promptly select 1 from dual;
select 'Prompt in a string' from dual;
-- Prompt in a comment
EOF
)"

assert_eq "a driver file's prompts are printed as SQL*Plus prints them, nothing else" \
"Installing tables ...
... skipped t_item.sql
>>> db/t_rest/tables/tables_ddl/t_item.1.sql
<<< db/t_rest/tables/tables_ddl/t_item.1.sql

indented, lower case" "${actual}"

rest_driver_prompt "@@tables/t_item.sql" > /dev/null
assert_eq "a line that is no prompt returns 1" "1" "$?"
rest_driver_prompt "Prompt >>> db/x/tables/t.sql" > /dev/null
assert_eq "a prompt returns 0" "0" "$?"

echo
echo "${passes} passed, ${failures} failed"
[[ ${failures} -eq 0 ]]
