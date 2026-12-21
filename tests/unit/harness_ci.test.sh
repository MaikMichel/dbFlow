#!/usr/bin/env bash
# Unit tests for the helpers of .github/workflows/harness.yml (#72), which keep
# the workflow's logic out of its YAML:
#   tests/ci/matrix.sh   which test cases a run selects, as the JSON matrix
#   tests/ci/nightly.sh  whether a nightly runs (develop changed since the last
#                        green nightly), with a stubbed gh
#   tests/ci/verdict.sh  the aggregate check `harness` over the job results
#   tests/ci/images.sh   waiting for the pinned images and pulling them, with
#                        a stubbed docker
# No database, no Docker and no network needed.
#
#   bash tests/unit/harness_ci.test.sh

DBFLOW_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
CI_DIR="${DBFLOW_DIR}/tests/ci"

failures=0
passes=0

pass() { passes=$((passes + 1)); echo "ok   - $1"; }
fail() { failures=$((failures + 1)); echo "FAIL - $1"; if [[ -n "${2:-}" ]]; then echo "       $2"; fi; }

assert_eq() {
  local name=$1 expected=$2 actual=$3
  if [[ "${expected}" == "${actual}" ]]; then pass "${name}"; else fail "${name}" "expected '${expected}', got '${actual}'"; fi
}

# matrix <event> [<cases>] : runs matrix.sh, sets $out (stdout) and $rc
matrix() {
  out="$(bash "${CI_DIR}/matrix.sh" "$@" 2>/dev/null)"
  rc=$?
}

ALL_JSON='["flex-sqlnet-sql","flex-sqlnet-sqlplus","multi-sqlnet-sql","multi-sqlnet-sqlplus","single-rest-oauth","single-rest-token","single-sqlnet-sql","single-sqlnet-sqlplus"]'
SMOKE_JSON='["single-rest-token","single-sqlnet-sqlplus"]'

#########################################
# matrix.sh: the case list of a run
#########################################

matrix push
assert_eq "push: exits 0" "0" "${rc}"
assert_eq "push: the smoke run (SMOKE=YES cases)" "${SMOKE_JSON}" "${out}"

matrix pull_request
assert_eq "pull_request: the full matrix" "${ALL_JSON}" "${out}"

matrix schedule
assert_eq "schedule: the full matrix" "${ALL_JSON}" "${out}"

matrix workflow_dispatch "single-sqlnet-sql,multi-sqlnet-sql"
assert_eq "dispatch with a list: exits 0" "0" "${rc}"
assert_eq "dispatch with a list: only those cases, in that order" '["single-sqlnet-sql","multi-sqlnet-sql"]' "${out}"

matrix workflow_dispatch all
assert_eq "dispatch all: the full matrix" "${ALL_JSON}" "${out}"

matrix workflow_dispatch smoke
assert_eq "dispatch smoke: the smoke run" "${SMOKE_JSON}" "${out}"

matrix workflow_dispatch ""
assert_eq "dispatch without cases: the smoke run" "${SMOKE_JSON}" "${out}"

matrix workflow_dispatch "single-sqlnet-sql,no-such-case"
assert_eq "dispatch with an unknown case: exits 2" "2" "${rc}"
assert_eq "dispatch with an unknown case: prints no matrix" "" "${out}"

matrix workflow_dispatch "--all"
assert_eq "dispatch with run.sh's --all also works" "${ALL_JSON}" "${out}"

# shellcheck disable=SC2016 # the input is meant to stay unexpanded
matrix workflow_dispatch '$(true)'
assert_eq "dispatch with shell code: exits 2" "2" "${rc}"

matrix release
assert_eq "an unknown event: exits 2" "2" "${rc}"
assert_eq "an unknown event: prints no matrix" "" "${out}"

# a tests/cases/ without SMOKE=YES cases: a copy of tests/ with one case
EMPTY_ROOT="$(mktemp -d)"
mkdir -p "${EMPTY_ROOT}/tests/cases" "${EMPTY_ROOT}/tests/ci" "${EMPTY_ROOT}/tests/lib"
cp "${DBFLOW_DIR}/tests/run.sh" "${EMPTY_ROOT}/tests/"
cp "${DBFLOW_DIR}/tests/lib/common.sh" "${EMPTY_ROOT}/tests/lib/"
cp "${CI_DIR}/matrix.sh" "${EMPTY_ROOT}/tests/ci/"
grep -v '^SMOKE=' "${DBFLOW_DIR}/tests/cases/single-sqlnet-sql.env" > "${EMPTY_ROOT}/tests/cases/single-sqlnet-sql.env"
out="$(bash "${EMPTY_ROOT}/tests/ci/matrix.sh" push 2>/dev/null)"
rc=$?
assert_eq "no SMOKE=YES case: exits 2, no empty matrix" "2" "${rc}"
assert_eq "no SMOKE=YES case: prints nothing" "" "${out}"

#########################################
# verdict.sh: the aggregate check harness
#########################################

# verdict <setup-result> <run> <cases-result> : sets $out and $rc
verdict() {
  out="$(bash "${CI_DIR}/verdict.sh" "$@" 2>&1)"
  rc=$?
}

verdict success true success
assert_eq "every case passed: green" "0" "${rc}"

verdict success true failure
assert_eq "a case failed: red" "1" "${rc}"

verdict success true cancelled
assert_eq "the cases were cancelled: red" "1" "${rc}"

verdict success true skipped
assert_eq "the cases were skipped although the run should test: red" "1" "${rc}"

verdict failure "" skipped
assert_eq "setup failed (no matrix): red" "1" "${rc}"

verdict cancelled "" skipped
assert_eq "setup cancelled: red" "1" "${rc}"

verdict success false skipped
assert_eq "a nightly with nothing new: cases skipped as decided, green" "0" "${rc}"
case "${out}" in
  *"nothing new"*) pass "a skipped nightly says why" ;;
  *) fail "a skipped nightly says why" "${out}" ;;
esac

verdict success false success
assert_eq "cases ran although setup said skip: red" "1" "${rc}"

verdict success true ""
assert_eq "no cases result: red" "1" "${rc}"

verdict success maybe success
assert_eq "an unknown run decision: red" "1" "${rc}"

#########################################
# nightly.sh: does the nightly run?
#########################################

# A stub gh on PATH: `gh api <path> [--jq <expr>]` answers with the JSON file
# of the path in STUB_GH (runs.json for the list of the workflow's green
# nightlies, artifacts-<run id>.json for a run's artifacts), filtered through
# jq like the real gh. Each call goes to STUB_GH/calls. With STUB_GH/fail the
# call fails.
STUB_GH="$(mktemp -d)"
STUB_BIN="$(mktemp -d)"
trap 'rm -rf "${EMPTY_ROOT}" "${STUB_GH}" "${STUB_BIN}"' EXIT
cat > "${STUB_BIN}/gh" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "${STUB_GH}/calls"
[[ -f "${STUB_GH}/fail" ]] && { echo "gh: HTTP 403" >&2; exit 1; }
[[ "$1" == "api" ]] || exit 1
path=$2 jq_expr="."
[[ "${3:-}" == "--jq" ]] && jq_expr=$4
case "${path}" in
  repos/owner/repo/actions/workflows/harness.yml/runs\?*event=schedule*status=success*) file=runs.json ;;
  repos/owner/repo/actions/runs/*/artifacts*) id=${path#repos/owner/repo/actions/runs/}; file="artifacts-${id%%/*}.json" ;;
  *) echo "gh stub: unexpected path ${path}" >&2; exit 1 ;;
esac
[[ -f "${STUB_GH}/${file}" ]] || { echo "gh: HTTP 404" >&2; exit 1; }
jq -r "${jq_expr}" "${STUB_GH}/${file}"
STUB
chmod +x "${STUB_BIN}/gh"

SHA_A=1111111111111111111111111111111111111111
SHA_B=2222222222222222222222222222222222222222

# green_nightlies <id>... : the workflow's green nightlies, newest first
green_nightlies() {
  local id json=""
  for id in "$@"; do json="${json:+${json},}{\"id\":${id},\"event\":\"schedule\",\"conclusion\":\"success\"}"; done
  echo "{\"total_count\":$#,\"workflow_runs\":[${json}]}" > "${STUB_GH}/runs.json"
}

# artifacts <run id> <name>... : the artifacts of a run
artifacts() {
  local id=$1 name json=""
  shift
  for name in "$@"; do json="${json:+${json},}{\"name\":\"${name}\",\"expired\":false}"; done
  echo "{\"total_count\":$#,\"artifacts\":[${json}]}" > "${STUB_GH}/artifacts-${id}.json"
}

# nightly <develop sha> : runs nightly.sh with the stub, sets $out (stdout), $err and $rc
nightly() {
  out="$(PATH="${STUB_BIN}:${PATH}" STUB_GH="${STUB_GH}" GITHUB_REPOSITORY=owner/repo \
         bash "${CI_DIR}/nightly.sh" "$@" 2>"${STUB_GH}/stderr")"
  rc=$?
  err="$(cat "${STUB_GH}/stderr")"
}

reset_stub() { rm -f "${STUB_GH}"/*; }

reset_stub
green_nightlies 30
artifacts 30 "harness-nightly-${SHA_A}"
nightly "${SHA_A}"
assert_eq "develop unchanged since the last green nightly: exits 0" "0" "${rc}"
assert_eq "develop unchanged since the last green nightly: skip" "run=false" "${out}"

nightly "${SHA_B}"
assert_eq "develop changed since the last green nightly: run" "run=true" "${out}"

reset_stub
green_nightlies
nightly "${SHA_A}"
assert_eq "no green nightly yet: run" "run=true" "${out}"

reset_stub
green_nightlies 30 20
artifacts 30 "harness-cases-x"
artifacts 20 "harness-nightly-${SHA_A}"
nightly "${SHA_A}"
assert_eq "the newest green run without a marker is passed over" "run=false" "${out}"

reset_stub
green_nightlies 30 20
artifacts 30 "harness-nightly-${SHA_B}"
artifacts 20 "harness-nightly-${SHA_A}"
nightly "${SHA_A}"
assert_eq "only the newest marker counts: develop moved on since, run" "run=true" "${out}"

reset_stub
touch "${STUB_GH}/fail"
nightly "${SHA_A}"
assert_eq "gh fails: exits 0" "0" "${rc}"
assert_eq "gh fails: run rather than skip" "run=true" "${out}"
case "${err}" in
  *"::warning::"*) pass "gh fails: a workflow warning says so" ;;
  *) fail "gh fails: a workflow warning says so" "${err}" ;;
esac

reset_stub
green_nightlies 30
artifacts 30 "harness-nightly-${SHA_A}"
nightly "not-a-sha"
assert_eq "a malformed sha: exits 2" "2" "${rc}"
assert_eq "a malformed sha: prints no decision" "" "${out}"

nightly --marker "${SHA_A}"
assert_eq "--marker: the artifact name the next nightly looks for" "harness-nightly-${SHA_A}" "${out}"

reset_stub
green_nightlies 30
artifacts 30 "$(bash "${CI_DIR}/nightly.sh" --marker "${SHA_B}")"
nightly "${SHA_B}"
assert_eq "--marker names what the lookup finds" "run=false" "${out}"

nightly --marker "abc"
assert_eq "--marker with a short sha: exits 2" "2" "${rc}"

#########################################
# images.sh: wait for the pinned images, pull them
#########################################

# A stub docker on PATH: `docker manifest inspect <ref>` succeeds when <ref>
# is a line of STUB_DOCKER/published; after STUB_DOCKER/publish_after calls
# every ref counts as published (test-images.yml finishing). Every call goes
# to STUB_DOCKER/calls.
STUB_DOCKER="$(mktemp -d)"
STUB_DOCKER_BIN="$(mktemp -d)"
trap 'rm -rf "${EMPTY_ROOT}" "${STUB_GH}" "${STUB_BIN}" "${STUB_DOCKER}" "${STUB_DOCKER_BIN}"' EXIT
cat > "${STUB_DOCKER_BIN}/docker" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "${STUB_DOCKER}/calls"
if [[ "$1 $2" == "manifest inspect" ]]; then
  n=$(grep -c '^manifest inspect' "${STUB_DOCKER}/calls")
  if [[ -f "${STUB_DOCKER}/publish_after" && ${n} -gt $(cat "${STUB_DOCKER}/publish_after") ]]; then exit 0; fi
  grep -qx "$3" "${STUB_DOCKER}/published" 2>/dev/null && exit 0
  echo "manifest unknown" >&2; exit 1
fi
exit 0
STUB
chmod +x "${STUB_DOCKER_BIN}/docker"

TAG="$(bash "${DBFLOW_DIR}/tests/images/build.sh" --tag)"
NGINX="nginx:$(sed -n 's/^NGINX_TAG=//p' "${DBFLOW_DIR}/tests/nginx/nginx.env")"
UPSTREAM=ghcr.io/maikmichel/dbflow-test-

# images <args>... : runs images.sh with the stub, sets $out (stdout+stderr), $rc, $dcalls
images() {
  : > "${STUB_DOCKER}/calls"
  out="$(PATH="${STUB_DOCKER_BIN}:${PATH}" STUB_DOCKER="${STUB_DOCKER}" IMAGES_POLL_SECONDS=0 IMAGES_POLL_TRIES=3 \
         bash "${CI_DIR}/images.sh" "$@" 2>&1)"
  rc=$?
  dcalls="$(cat "${STUB_DOCKER}/calls")"
}

rm -f "${STUB_DOCKER}"/*
printf '%s\n' "${UPSTREAM}runner:${TAG}" "${UPSTREAM}ords:${TAG}" "${UPSTREAM}db:${TAG}" > "${STUB_DOCKER}/published"
images wait
assert_eq "wait, the pinned tag is published: exits 0" "0" "${rc}"
assert_eq "wait, published: asks once per image, under the upstream prefix" \
  "manifest inspect ${UPSTREAM}runner:${TAG}
manifest inspect ${UPSTREAM}ords:${TAG}
manifest inspect ${UPSTREAM}db:${TAG}" "${dcalls}"

rm -f "${STUB_DOCKER}"/*
echo 4 > "${STUB_DOCKER}/publish_after"
images wait
assert_eq "wait, the tag gets published while waiting (test-images.yml running): exits 0" "0" "${rc}"
case "${out}" in
  *"not published yet"*) pass "wait: says what it waits for" ;;
  *) fail "wait: says what it waits for" "${out}" ;;
esac

rm -f "${STUB_DOCKER}"/*
printf '%s\n' "${UPSTREAM}runner:${TAG}" > "${STUB_DOCKER}/published"
images wait
assert_eq "wait, never published: exits 1 after the last try" "1" "${rc}"
assert_eq "wait, never published: tries IMAGES_POLL_TRIES times" "3" "$(grep -c "db:${TAG}" <<< "${dcalls}")"
case "${out}" in
  *"::error::"*"${TAG}"*"test-images.yml"*) pass "wait, never published: a workflow error names the tag and test-images.yml" ;;
  *) fail "wait, never published: a workflow error names the tag and test-images.yml" "${out}" ;;
esac

rm -f "${STUB_DOCKER}"/*
images pull
assert_eq "pull: exits 0" "0" "${rc}"
assert_eq "pull: the pinned images under the upstream prefix and the pinned nginx" \
  "pull ${UPSTREAM}runner:${TAG}
pull ${UPSTREAM}ords:${TAG}
pull ${UPSTREAM}db:${TAG}
pull ${NGINX}" "${dcalls}"

rm -f "${STUB_DOCKER}"/*
: > "${STUB_DOCKER}/calls"
out="$(PATH="${STUB_DOCKER_BIN}:${PATH}" STUB_DOCKER="${STUB_DOCKER}" IMAGE_PREFIX=dbflow-test- \
       bash "${CI_DIR}/images.sh" pull 2>&1)"
assert_eq "pull: IMAGE_PREFIX overrides the prefix, as for run.sh" "pull dbflow-test-runner:${TAG}" \
  "$(head -n 1 "${STUB_DOCKER}/calls")"

images bogus
assert_eq "an unknown action: exits 2" "2" "${rc}"

#########################################
echo
echo "${passes} passed, ${failures} failed"
[[ ${failures} -eq 0 ]]
