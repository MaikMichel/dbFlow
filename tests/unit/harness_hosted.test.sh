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

# call_of <answer-name> : the stub curl's line of the request answered into
# .../answers/<answer-name>
call_of() { grep -F -- "/answers/$1 " "${WORK}/calls"; }

# the browser headers rest_curl in lib.sh sends, as HOSTED_BROWSER_HEADERS
hosted_load_browser_headers "${DBFLOW_DIR}/lib.sh"

# browser_headers_in <call> : the browser headers the stub's line of a
# request carries, "; "-separated; missing_browser_headers <call> : those
# it lacks
browser_headers_in() {
  local header found=""
  for header in ${HOSTED_BROWSER_HEADERS[@]+"${HOSTED_BROWSER_HEADERS[@]}"}; do
    [[ "$1" == *"header = \"${header}\""* ]] && found="${found}${header}; "
  done
  echo "${found}"
}
missing_browser_headers() {
  local header missing=""
  for header in ${HOSTED_BROWSER_HEADERS[@]+"${HOSTED_BROWSER_HEADERS[@]}"}; do
    [[ "$1" == *"header = \"${header}\""* ]] || missing="${missing}${header}; "
  done
  echo "${missing}"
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

# the case file is read, never run (docs/adr/0008)
cp "${WORK}/hosted.env" "${WORK}/code.env"
echo "APP_ID=\$(touch '${WORK}/ran')" >> "${WORK}/code.env"
hosted --i-own-this-workspace "${WORK}/code.env"
assert_eq "a case file with shell code exits 2" "2" "${rc}"
assert_eq "without running it" "NO" "$([[ -e "${WORK}/ran" ]] && echo YES || echo NO)"
has "and names the line" "code.env:6:" "${out}"
assert_eq "before any request" "" "${calls}"

# the run's folder: only one the run makes, or an empty one, outside git.
# Real git (the check needs it), a stub curl, so a refusal that fails sends nothing
mkdir -p "${WORK}/bin-curl" "${WORK}/full"
# this one also records the headers rest_request gives it on stdin
# (--config -), tab-separated in brackets before the arguments
cat > "${WORK}/bin-curl/curl" <<EOF
#!/usr/bin/env bash
cfg=""
case " \$* " in *" --config - "*) cfg="\$(tr '\n' '\t')" ;; esac
echo "curl [\${cfg}] \$*" >> "${WORK}/calls"
exit 0
EOF
chmod +x "${WORK}/bin-curl/curl"
echo keep > "${WORK}/full/mine.txt"
out="$(PATH="${WORK}/bin-curl:${PATH}" HOSTED_WORK="${WORK}/full" bash "${HOSTED}" --i-own-this-workspace "${WORK}/hosted.env" 2>&1 < /dev/null)"
assert_eq "a HOSTED_WORK that is not empty exits 2" "2" "$?"
assert_eq "and stays as it is" "keep" "$(cat "${WORK}/full/mine.txt" 2> /dev/null)"
has "and says why" "not empty" "${out}"

out="$(PATH="${WORK}/bin-curl:${PATH}" HOSTED_WORK="${DBFLOW_DIR}/tests/out/hosted-unit-test" bash "${HOSTED}" --i-own-this-workspace "${WORK}/hosted.env" 2>&1 < /dev/null)"
assert_eq "a HOSTED_WORK inside a git work tree (the dbFlow checkout) exits 2" "2" "$?"
assert_eq "and is not created" "NO" "$([[ -e "${DBFLOW_DIR}/tests/out/hosted-unit-test" ]] && echo YES || echo NO)"
has "and says why" "git" "${out}"

# a whole run against the stub curl (every request answered with nothing, so
# it fails): the client token is taken out of the apply.env files it wrote
rm -f "${WORK}/calls"
out="$(PATH="${WORK}/bin-curl:${PATH}" HOSTED_WORK="${WORK}/run-full" bash "${HOSTED}" --i-own-this-workspace "${WORK}/hosted.env" 2>&1 < /dev/null)"
assert_eq "a run whose requests all fail exits 1" "1" "$?"
assert_eq "it wrote apply.env for the project and the instance" "YES" \
  "$([[ -f "${WORK}/run-full/project/apply.env" && -f "${WORK}/run-full/instance/apply.env" ]] && echo YES || echo NO)"
assert_eq "on exit the client token is no longer in them" "" \
  "$(grep -l 0123456789abcdef "${WORK}/run-full/project/apply.env" "${WORK}/run-full/instance/apply.env")"
has "and the run says so" "the client token was removed from " "${out}"
has "naming the files" "run-full/project/apply.env and " "${out}"
assert_eq "the probes' apply.env is written with env_file_set" 'REST_SQL_URL="https://apex.example.com/ords/my_schema/dbflow/deploy"' \
  "$(cat "${WORK}/run-full/probe/apply.env")"
assert_eq "the user-agent probe sends the canary's POST compile, twice" "2" \
  "$(grep -E -- '/answers/ua-[a-z]+\.json .*-X POST --data-binary @[^ ]*/answers/canary\.sql [^ ]*/compile$' "${WORK}/calls" | wc -l | tr -d ' ')"
# the probe sends --compressed through rest_request, as rest_curl does (#144):
# both variants send it and differ only in the headers
assert_eq "both variants of the user-agent probe send --compressed" "2" \
  "$(grep -E -- '/answers/ua-(dbflow|browser)\.json ' "${WORK}/calls" | grep -c -- ' --compressed ')"

# the canary requests and the APEX query send the browser headers of
# rest_curl, as the probe's browser variant does: Akamai resets a request
# with curl's user agent. The dbFlow/<version> variant does not (#146)
for answer in canary-underscore.json canary-hyphen.json apex-version.json ua-browser.json; do
  call="$(call_of "${answer}")"
  assert_eq "the request answered into ${answer} is sent once" "1" "$(call_of "${answer}" | wc -l | tr -d ' ')"
  assert_eq "it sends every browser header of rest_curl" "" "$(missing_browser_headers "${call}")"
done
call="$(call_of ua-dbflow.json)"
has "the dbFlow/<version> variant of the probe sends its own user agent" 'header = "User-Agent: dbFlow/' "${call}"
assert_eq "and none of the browser headers" "" "$(browser_headers_in "${call}")"

# a run against a stub curl that answers every request with HTTP 200 and
# success, so apply.sh passes and steps 2 and 3 reach checks.sql: the checks
# requests send the browser headers too (#146)
mkdir -p "${WORK}/bin-ok"
cat > "${WORK}/bin-ok/curl" <<EOF
#!/usr/bin/env bash
answer='{"success":true,"message":"ok","api_level":99}'
cfg="" out="" prev=""
case " \$* " in *" --config - "*) cfg="\$(tr '\n' '\t')" ;; esac
echo "curl [\${cfg}] \$*" >> "${WORK}/calls-ok"
for arg in "\$@"; do [[ "\${prev}" == "-o" ]] && out="\${arg}"; prev="\${arg}"; done
[[ -n "\${out}" ]] && printf '%s' "\${answer}" > "\${out}"
case " \$* " in *" -w "*) printf 200 ;; *) [[ -n "\${out}" ]] || printf '%s' "\${answer}" ;; esac
exit 0
EOF
chmod +x "${WORK}/bin-ok/curl"
PATH="${WORK}/bin-ok:${PATH}" HOSTED_WORK="${WORK}/run-ok" bash "${HOSTED}" --i-own-this-workspace "${WORK}/hosted.env" > /dev/null 2>&1 < /dev/null
for version in v1 v2; do
  call="$(grep -F -- "/steps/checks-${version}.json " "${WORK}/calls-ok")"
  assert_eq "the checks of fixture ${version} are sent" "YES" "$([[ -n "${call}" ]] && echo YES || echo NO)"
  assert_eq "they send every browser header of rest_curl" "" "$(missing_browser_headers "${call}")"
done

#########################################
# hosted_case_check <file> / hosted_case_value <file> <key>
#########################################

cat > "${WORK}/case_ok.env" <<'CASE'
# a comment
  # an indented one

REST_SQL_URL=https://apex.example.com/ords/a/dbflow/deploy
export WORKSPACE="my ws"   # a trailing comment
  SCHEMA='my_schema'
APP_ID=1
APP_ID=171717
PROJECT="a#b"
CASE
assert_eq "comments, blank lines and plain, quoted or exported assignments pass" "0" \
  "$(hosted_case_check "${WORK}/case_ok.env" > /dev/null 2>&1; echo $?)"
assert_eq "an unquoted value" "https://apex.example.com/ords/a/dbflow/deploy" "$(hosted_case_value "${WORK}/case_ok.env" REST_SQL_URL)"
assert_eq "a double-quoted one with export and a trailing comment" "my ws" "$(hosted_case_value "${WORK}/case_ok.env" WORKSPACE)"
assert_eq "a single-quoted, indented one" "my_schema" "$(hosted_case_value "${WORK}/case_ok.env" SCHEMA)"
assert_eq "the last assignment wins, as when sourced" "171717" "$(hosted_case_value "${WORK}/case_ok.env" APP_ID)"
assert_eq "a # inside quotes is part of the value" "a#b" "$(hosted_case_value "${WORK}/case_ok.env" PROJECT)"
assert_eq "a key that is not set is empty" "" "$(hosted_case_value "${WORK}/case_ok.env" REST_PROXY)"

for line in 'APP_ID=$(id)' 'APP_ID=`id`' 'APP_ID="$(id)"' 'APP_ID=${HOME}' 'APP_ID="$HOME"' 'APP_ID=1; id' \
            'APP_ID=1 && id' 'id' 'if true; then APP_ID=1; fi' 'APP_ID="a' 'APP_ID=a b' 'APP_ID=( 1 2 )' 'APP_ID=1 > x'; do
  printf '%s\n' "${line}" > "${WORK}/case_bad.env"
  msg="$(hosted_case_check "${WORK}/case_bad.env" 2>&1)"
  assert_eq "refused: ${line}" "1" "$(hosted_case_check "${WORK}/case_bad.env" > /dev/null 2>&1; echo $?)"
done
has "a refusal names the file, line number and line" "case_bad.env:1: APP_ID=1 > x" "${msg}"

#########################################
# hosted_work_check <dir>
#########################################

assert_eq "a folder that does not exist yet, outside git, is accepted" "0" \
  "$(hosted_work_check "${WORK}/new/run" > /dev/null 2>&1; echo $?)"
mkdir -p "${WORK}/empty"
assert_eq "an empty folder is accepted" "0" "$(hosted_work_check "${WORK}/empty" > /dev/null 2>&1; echo $?)"
assert_eq "a folder that is not empty is refused" "1" "$(hosted_work_check "${WORK}/full" > /dev/null 2>&1; echo $?)"
assert_eq "a file is refused" "1" "$(hosted_work_check "${WORK}/full/mine.txt" > /dev/null 2>&1; echo $?)"
assert_eq "a folder inside a git work tree is refused" "1" \
  "$(hosted_work_check "${DBFLOW_DIR}/tests/out/x/y" > /dev/null 2>&1; echo $?)"
git init -q "${WORK}/repo"
assert_eq "also in the git folder itself" "1" "$(hosted_work_check "${WORK}/repo/.git/x" > /dev/null 2>&1; echo $?)"

#########################################
# hosted_remove_token <file>... / hosted_files_holding <text> <dir>
#########################################

mkdir -p "${WORK}/tok/project" "${WORK}/tok/instance"
printf 'REST_SQL_URL="https://x"\nREST_CLIENT_TOKEN="0123456789abcdef"\n  export REST_CLIENT_TOKEN=0123456789abcdef\nREST_PROXY=\n' > "${WORK}/tok/project/apply.env"
chmod 600 "${WORK}/tok/project/apply.env"
cp -p "${WORK}/tok/project/apply.env" "${WORK}/tok/instance/apply.env"
echo "a log with 0123456789abcdef in it" > "${WORK}/tok/step.log"
hosted_remove_token "${WORK}/tok/project/apply.env" "${WORK}/tok/instance/apply.env" "${WORK}/tok/none.env"
assert_eq "the token lines are gone from apply.env" 'REST_SQL_URL="https://x"
REST_PROXY=' "$(cat "${WORK}/tok/project/apply.env")"
assert_eq "from the instance's too" "0" "$(grep -c 0123456789abcdef "${WORK}/tok/instance/apply.env")"
assert_eq "the file keeps its mode" "600" "$(stat -c '%a' "${WORK}/tok/project/apply.env" 2> /dev/null || stat -f '%Lp' "${WORK}/tok/project/apply.env")"
assert_eq "no file is left for one that was not there" "NO" "$([[ -e "${WORK}/tok/none.env" ]] && echo YES || echo NO)"
assert_eq "the files still holding it are named" "${WORK}/tok/step.log" "$(hosted_files_holding 0123456789abcdef "${WORK}/tok")"
assert_eq "a text starting with - is no option of grep" "" "$(hosted_files_holding -v "${WORK}/tok/project")"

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
# hosted_load_browser_headers: the same headers, one array element each
assert_eq "hosted_load_browser_headers: one element per header" \
  "$(grep -c ': ' <<< "${headers}")" "${#HOSTED_BROWSER_HEADERS[@]}"
assert_eq "the first is the browser user agent" "$(head -n 1 <<< "${headers}")" "${HOSTED_BROWSER_HEADERS[0]}"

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
