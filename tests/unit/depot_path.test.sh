#!/usr/bin/env bash
# Unit tests for DEPOT_PATH (issue #162): build.sh writes the artifact to a
# relative depot, seen from the project, and to an absolute one as it is.
# Also the hint setup.sh --copyto ends with (issue #164).
# apply.sh with an absolute depot: stop_on_errors.test.sh. No database needed.
#
#   bash tests/unit/depot_path.test.sh

DBFLOW_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT

failures=0
passes=0

pass() { passes=$((passes + 1)); echo "ok   - $1"; }
fail() { failures=$((failures + 1)); echo "FAIL - $1"; if [[ -n "${2:-}" ]]; then echo "       $2"; fi; }

# build <project name> <DEPOT_PATH> : builds init 1.0.0 in a new project,
# sets $out and $rc
build() {
  local dir="${WORK}/$1"
  mkdir -p "${dir}/db/app/tables"
  ln -s "${DBFLOW_DIR}" "${dir}/.dbFlow"
  printf 'PROJECT=demo\nPROJECT_MODE=SINGLE\nAPP_SCHEMA=app\nWORKSPACE=demo\n' > "${dir}/build.env"
  printf 'DEPOT_PATH=%s\nSTAGE=develop\nLOG_PATH=_logs\n' "$2" > "${dir}/apply.env"
  echo "create table t1 (id number);" > "${dir}/db/app/tables/t1.sql"
  git -C "${dir}" init -q
  git -C "${dir}" checkout -q -b develop
  git -C "${dir}" add build.env db
  git -C "${dir}" -c user.name=test -c user.email=test@example.com commit -q -m init
  out="$(cd "${dir}" && DBFLOW_JENKINS=1 ./.dbFlow/build.sh --init --version 1.0.0 2>&1 < /dev/null)"
  rc=$?
}

mkdir -p "${WORK}/rel_depot" "${WORK}/abs_depot"

build relative ../rel_depot
if [[ ${rc} -eq 0 && -f "${WORK}/rel_depot/develop/init_1.0.0.tar.gz" ]]; then
  pass "relative DEPOT_PATH: the artifact is in the depot"
else
  fail "relative DEPOT_PATH: the artifact is in the depot" "rc=${rc} ${out}"
fi

build absolute "${WORK}/abs_depot"
if [[ ${rc} -eq 0 && -f "${WORK}/abs_depot/develop/init_1.0.0.tar.gz" ]]; then
  pass "absolute DEPOT_PATH: the artifact is in the depot"
else
  fail "absolute DEPOT_PATH: the artifact is in the depot" "rc=${rc} ${out}"
fi
if [[ ! -e "${WORK}/absolute/${WORK#/}" ]]; then
  pass "absolute DEPOT_PATH: no copy of the path inside the project"
else
  fail "absolute DEPOT_PATH: no copy of the path inside the project"
fi

if grep -Eq '\.dbFlow/setup\.sh [a-z]' "${DBFLOW_DIR}/setup.sh"; then
  fail "setup.sh: every hint calls setup.sh with an option" "$(grep -E '\.dbFlow/setup\.sh [a-z]' "${DBFLOW_DIR}/setup.sh")"
else
  pass "setup.sh: every hint calls setup.sh with an option"
fi

echo
echo "${passes} passed, ${failures} failed"
[[ ${failures} -eq 0 ]]
