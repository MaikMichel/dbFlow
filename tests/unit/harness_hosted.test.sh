#!/usr/bin/env bash
# Unit tests for the hosted run (#67; GLOSSARY.md: Hosted run):
# tests/manual/hosted-rest.sh refuses to run without --i-own-this-workspace,
# and the helpers of tests/lib/hosted.sh: the instance host, the dbFlow and
# APEX versions, checks.sql for REST and the summary for the release checklist.
# No database, no network and no Docker needed (curl is a stub).
#
#   bash tests/unit/harness_hosted.test.sh

DBFLOW_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
HOSTED="${DBFLOW_DIR}/tests/manual/hosted-rest.sh"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/harness_hosted.XXXXXX")"
trap 'rm -rf "${WORK}"' EXIT

# shellcheck source=../lib/hosted.sh
source "${DBFLOW_DIR}/tests/lib/hosted.sh"

failures=0
passes=0

pass() { passes=$((passes + 1)); echo "ok   - $1"; }
fail() { failures=$((failures + 1)); echo "FAIL - $1"; if [[ -n "${2:-}" ]]; then echo "       $2"; fi; }

assert_eq() {
  local name=$1 expected=$2 actual=$3
  if [[ "${expected}" == "${actual}" ]]; then pass "${name}"; else fail "${name}" "expected '${expected}', got '${actual}'"; fi
}

# has <name> <text> <haystack> : whether the haystack holds the text
has() {
  if [[ "$3" == *"$2"* ]]; then pass "$1"; else fail "$1" "'$2' not in: $3"; fi
}

#########################################
# the guard: no request without --i-own-this-workspace
#########################################

# a stub curl (and git, which a run would call first) that only records it was called
mkdir -p "${WORK}/bin"
for cmd in curl git; do
  printf '#!/usr/bin/env bash\necho "%s $*" >> "%s/calls"\nexit 0\n' "${cmd}" "${WORK}" > "${WORK}/bin/${cmd}"
  chmod +x "${WORK}/bin/${cmd}"
done
cat > "${WORK}/hosted.env" <<'EOF'
REST_SQL_URL=https://apex.example.com/ords/my_schema/dbflow/deploy
REST_CLIENT_TOKEN=0123456789abcdef
WORKSPACE=my_ws
SCHEMA=my_schema
APP_ID=171717
EOF

# hosted <args>... : runs hosted-rest.sh against the stubs; sets $out, $rc and $calls
hosted() {
  rm -f "${WORK}/calls"
  out="$(PATH="${WORK}/bin:${PATH}" HOSTED_WORK="${WORK}/run" bash "${HOSTED}" "$@" 2>&1 < /dev/null)"
  rc=$?
  calls="$(cat "${WORK}/calls" 2> /dev/null)"
}

hosted "${WORK}/hosted.env"
assert_eq "without --i-own-this-workspace it exits 2" "2" "${rc}"
assert_eq "before any request (or anything else)" "" "${calls}"
has "and says it clears the schema" "clears the schema" "${out}"

hosted --i-own-this-workspace
assert_eq "without a case file it exits 2" "2" "${rc}"
assert_eq "before any request" "" "${calls}"

hosted --i-own-this-workspace "${WORK}/none.env"
assert_eq "with a case file that does not exist it exits 2" "2" "${rc}"

grep -v '^APP_ID=' "${WORK}/hosted.env" > "${WORK}/no_app_id.env"
hosted --i-own-this-workspace "${WORK}/no_app_id.env"
assert_eq "with a key missing from the case file it exits 2" "2" "${rc}"
has "and names the key" "APP_ID" "${out}"
assert_eq "before any request" "" "${calls}"

hosted --help
assert_eq "--help exits 0" "0" "${rc}"
assert_eq "and sends nothing" "" "${calls}"

#########################################
# hosted_host <url> / hosted_dbflow_version <changelog>
#########################################

assert_eq "the instance host of an https URL" "apex.example.com" \
  "$(hosted_host https://apex.example.com/ords/my_schema/dbflow/deploy)"
assert_eq "with a port" "ords:8080" "$(hosted_host http://ords:8080/ords/x/dbflow/deploy)"

printf '# Changelog\n\n## [4.0.0 - unreleased]\n- New: x\n\n## [3.3.1 - 2026-01-01]\n' > "${WORK}/CHANGELOG.md"
assert_eq "the dbFlow version is the newest CHANGELOG heading's" "4.0.0" "$(hosted_dbflow_version "${WORK}/CHANGELOG.md")"

#########################################
# hosted_browser_headers <lib.sh>
#########################################

headers="$(hosted_browser_headers "${DBFLOW_DIR}/lib.sh")"
has "the browser user agent apply.sh sends" "user-agent: Mozilla/5.0" "${headers}"
has "and its sec-fetch headers" "sec-fetch-mode: navigate" "${headers}"
assert_eq "one header per line, as many as rest_curl sends" \
  "$(sed -n '/^function rest_curl()/,/^}/p' "${DBFLOW_DIR}/lib.sh" | sed -n '/browser_args=(/,/^  )$/p' | grep -c -- '--header')" \
  "$(grep -c ': ' <<< "${headers}")"

#########################################
# hosted_apex_version_of <json-file>
#########################################

# the answer of the APEX version probe (it raises the version as its error)
printf '{"success":false,"error":true,"code":-20999,"message":"ORA-20999: DBFLOW_APEX_VERSION=26.2.0\\nORA-06512: at line 4"}' \
  > "${WORK}/apex.json"
assert_eq "the APEX version from the probe's answer" "26.2.0" "$(hosted_apex_version_of "${WORK}/apex.json")"
printf '{"success":false,"error":"Unauthorized","status":401}' > "${WORK}/apex401.json"
assert_eq "no version in another answer" "" "$(hosted_apex_version_of "${WORK}/apex401.json")"

#########################################
# hosted_checks_script <checks.sql> <data> <logic> <app> <app-id> <workspace>
#########################################

script="$(hosted_checks_script "${DBFLOW_DIR}/tests/fixtures/v2/checks.sql" my_schema my_schema my_schema 171717 my_ws)"
assert_eq "no substitution variable is left for REST, which has none" "" "$(grep -n '&' <<< "${script}")"
has "the schemas are in the block" "c_data   constant varchar2(128) := upper('my_schema');" "${script}"
has "the APP_ID too" "c_app_id constant number        := to_number('171717');" "${script}"
has "and the workspace" "c_ws     constant varchar2(255) := upper('my_ws');" "${script}"
assert_eq "no exit, which rest_compile would run as a statement" "" "$(grep -niE '^[[:space:]]*exit[[:space:]]*;?[[:space:]]*$' <<< "${script}")"
assert_eq "the block still ends with its slash" "/" "$(tail -n 1 <<< "${script}")"

#########################################
# hosted_summary <results> <sha> <host> <apex> <date> <dbflow-version>
#########################################

cat > "${WORK}/results" <<'EOF'
judged|pass|test_endpoints.sh
info|pass|underscore canary: the legacy file_name header was dropped, file-name arrived
info|fail|user agent dbFlow/4.0.0: HTTP 403, blocked
info|pass|browser headers: HTTP 200, passed
judged|pass|step 1: generate the project
judged|fail|step 2: fixture v1
EOF
summary="$(hosted_summary "${WORK}/results" 0123abc apex.example.com 26.2.0 2026-12-21 4.0.0)"
summary_rc=$?
assert_eq "a failed judged step fails the summary" "1" "${summary_rc}"
has "it names the commit" "commit:   0123abc" "${summary}"
has "the instance host" "instance: apex.example.com" "${summary}"
has "the APEX version" "APEX:     26.2.0" "${summary}"
has "the date" "date:     2026-12-21" "${summary}"
has "a judged step" "- [x] PASS test_endpoints.sh" "${summary}"
has "a failed judged step" "- [ ] FAIL step 2: fixture v1" "${summary}"
has "the canary is informational" "- INFO (not judged) underscore canary: the legacy file_name header was dropped, file-name arrived" "${summary}"
has "so is the user-agent probe, even when it is blocked" "- INFO (not judged) user agent dbFlow/4.0.0: HTTP 403, blocked" "${summary}"
has "the result" "result: FAIL" "${summary}"

grep -v '|fail|step 2' "${WORK}/results" > "${WORK}/results_green"
summary="$(hosted_summary "${WORK}/results_green" 0123abc apex.example.com 26.2.0 2026-12-21 4.0.0)"
assert_eq "a blocked user agent alone does not fail it" "0" "$?"
has "the result" "result: PASS" "${summary}"

#########################################

echo
echo "${passes} passed, ${failures} failed"
[[ ${failures} -eq 0 ]]
