#!/usr/bin/env bash
# Unit tests for the agent skills (issue #61, GLOSSARY.md "Agent skill" and
# "Routing block"): `setup.sh --agents [claude,codex]` copies the three skills
# dbflow-exec-sql, dbflow-build and dbflow-apply to .claude/skills/ and/or
# .agents/skills/ and writes the routing block into CLAUDE.md and/or
# AGENTS.md. build.sh and exec-sql.sh warn on a stale copy, apply.sh doesn't.
# No database needed. The question for the targets runs under script(1).
#
#   bash tests/unit/agent_skills.test.sh

DBFLOW_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT

SKILLS=( dbflow-exec-sql dbflow-build dbflow-apply )

failures=0
passes=0

pass() { passes=$((passes + 1)); echo "ok   - $1"; }
fail() { failures=$((failures + 1)); echo "FAIL - $1"; if [[ -n "${2:-}" ]]; then echo "       $2"; fi; }

assert_eq() {
  local name=$1 expected=$2 actual=$3
  if [[ "${expected}" == "${actual}" ]]; then pass "${name}"; else fail "${name}" "expected '${expected}', got '${actual}'"; fi
}

assert_contains() {
  local name=$1 needle=$2 haystack=$3
  if [[ "${haystack}" == *"${needle}"* ]]; then pass "${name}"; else fail "${name}" "expected to find '${needle}' in: ${haystack}"; fi
}

assert_not_contains() {
  local name=$1 needle=$2 haystack=$3
  if [[ "${haystack}" != *"${needle}"* ]]; then pass "${name}"; else fail "${name}" "did not expect '${needle}' in: ${haystack}"; fi
}

# assert_skills <name> <project> <dir>: all three skills are in <dir>
assert_skills() {
  local name=$1 project=$2 dir=$3 skill missing=()
  for skill in "${SKILLS[@]}"; do
    [[ -f "${project}/${dir}/${skill}/SKILL.md" && ! -L "${project}/${dir}/${skill}" ]] || missing+=( "${skill}" )
  done
  if [[ ${#missing[@]} -eq 0 ]]; then pass "${name}"; else fail "${name}" "missing in ${dir}: ${missing[*]}"; fi
}

# assert_no_path <name> <project> <path>
assert_no_path() {
  if [[ ! -e "$2/$3" ]]; then pass "$1"; else fail "$1" "unexpected: $3"; fi
}

# Creates an empty project dir with .dbFlow in it, prints its path.
make_project() {
  local project
  project="$(mktemp -d "${WORK}/project.XXXXXX")"
  ln -s "${DBFLOW_DIR}" "${project}/.dbFlow"
  echo "${project}"
}

# Runs a command with a timeout, so a script waiting for input fails the test
# instead of hanging it. Prints the output, then "rc=<exit code>".
run_bounded() {
  local secs=$1; shift
  local out rc
  out="$( "$@" 2>&1 & pid=$!
          ( sleep "${secs}"; kill -9 "${pid}" ) >/dev/null 2>&1 & watcher=$!
          wait "${pid}"; rc=$?
          kill "${watcher}" 2>/dev/null
          exit "${rc}" )"
  rc=$?
  printf '%s\nrc=%s\n' "${out}" "${rc}"
}

# setup <project> <args...>: runs setup.sh in the project, without a terminal
setup() {
  local project=$1; shift
  run_bounded 20 bash -c "cd '${project}' && bash .dbFlow/setup.sh $* < /dev/null"
}

echo "# setup.sh --agents <value> installs the skills to the chosen targets"

p="$(make_project)"
out="$(setup "${p}" --agents codex)"
assert_contains "--agents codex succeeds" "rc=0" "${out}"
assert_skills "--agents codex installs all three skills to .agents/skills" "${p}" ".agents/skills"
assert_no_path "--agents codex installs nothing to .claude/skills" "${p}" ".claude/skills"

echo
echo "${passes} passed, ${failures} failed"
[[ ${failures} -eq 0 ]]
