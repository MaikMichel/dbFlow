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

# Runs bash <file> with stdin on a pty, typing $2 into it. Output without CRs.
on_tty() {
  if [[ "$(uname)" == "Darwin" ]]; then
    { printf '%b' "${2:-}"; sleep 1; } | script -q /dev/null bash "$1" 2>&1 | tr -d '\r'
  else
    { printf '%b' "${2:-}"; sleep 1; } | script -qec "bash '$1'" /dev/null 2>&1 | tr -d '\r'
  fi
}

# setup_tty <project> <keys> <args...>: runs setup.sh in the project on a
# terminal, without DBFLOW_JENKINS, typing <keys>
setup_tty() {
  local project=$1 keys=$2 file; shift 2
  file="$(mktemp "${WORK}/tty.XXXXXX")"
  printf '%s\n' "unset DBFLOW_JENKINS; cd '${project}' && bash .dbFlow/setup.sh $*; echo rc=\$?" > "${file}"
  run_bounded 20 on_tty "${file}" "${keys}"
}

# block_count <file>: how many routing blocks the file holds
block_count() {
  grep -c -- '<!-- dbFlow:BEGIN skills -->' "$1" 2>/dev/null || true
}

echo "# setup.sh --agents <value> installs the skills to the chosen targets"

p="$(make_project)"
out="$(setup "${p}" --agents codex)"
assert_contains "--agents codex succeeds" "rc=0" "${out}"
assert_skills "--agents codex installs all three skills to .agents/skills" "${p}" ".agents/skills"
assert_no_path "--agents codex installs nothing to .claude/skills" "${p}" ".claude/skills"

p="$(make_project)"
out="$(setup "${p}" --agents claude)"
assert_contains "--agents claude succeeds" "rc=0" "${out}"
assert_skills "--agents claude installs all three skills to .claude/skills" "${p}" ".claude/skills"
assert_no_path "--agents claude installs nothing to .agents/skills" "${p}" ".agents/skills"

p="$(make_project)"
out="$(setup "${p}" --agents claude,codex)"
assert_contains "--agents claude,codex succeeds" "rc=0" "${out}"
assert_skills "--agents claude,codex installs to .claude/skills" "${p}" ".claude/skills"
assert_skills "--agents claude,codex installs to .agents/skills" "${p}" ".agents/skills"

p="$(make_project)"
out="$(setup "${p}" --agents cursor)"
assert_not_contains "an unknown target fails" "rc=0" "${out}"
assert_contains "an unknown target is named" "cursor" "${out}"
assert_no_path "an unknown target installs nothing" "${p}" ".agents"

echo "# without a value: CI mode installs both, a terminal asks"

p="$(make_project)"
out="$(setup "${p}" --agents)"
assert_contains "--agents in CI mode succeeds without waiting" "rc=0" "${out}"
assert_skills "--agents in CI mode installs to .claude/skills" "${p}" ".claude/skills"
assert_skills "--agents in CI mode installs to .agents/skills" "${p}" ".agents/skills"

p="$(make_project)"
out="$(DBFLOW_JENKINS=1 setup "${p}" --agents)"
assert_contains "--agents with DBFLOW_JENKINS succeeds" "rc=0" "${out}"
assert_skills "--agents with DBFLOW_JENKINS installs both" "${p}" ".agents/skills"

p="$(make_project)"
out="$(setup_tty "${p}" '\n' --agents)"
assert_contains "--agents on a terminal asks for the targets" "Choice [3]" "${out}"
assert_skills "the default answer installs to .claude/skills" "${p}" ".claude/skills"
assert_skills "the default answer installs to .agents/skills" "${p}" ".agents/skills"

p="$(make_project)"
out="$(setup_tty "${p}" '1\n' --agents)"
assert_skills "answer 1 installs to .claude/skills" "${p}" ".claude/skills"
assert_no_path "answer 1 installs nothing to .agents/skills" "${p}" ".agents/skills"

p="$(make_project)"
out="$(setup_tty "${p}" '' --agents codex)"
assert_not_contains "a value skips the question" "Choice [3]" "${out}"
assert_skills "a value on a terminal installs to its target" "${p}" ".agents/skills"

echo "# running it again refreshes the copies"

p="$(make_project)"
setup "${p}" --agents codex > /dev/null
echo "edited" > "${p}/.agents/skills/dbflow-build/SKILL.md"
echo "left over" > "${p}/.agents/skills/dbflow-build/old.md"
mkdir -p "${p}/.agents/skills/my-own-skill" && echo "mine" > "${p}/.agents/skills/my-own-skill/SKILL.md"
out="$(setup "${p}" --agents codex)"
assert_contains "running --agents again succeeds" "rc=0" "${out}"
assert_eq "an edited skill is replaced by the submodule copy" "" \
  "$(diff "${DBFLOW_DIR}/docs/agents/skills/dbflow-build/SKILL.md" "${p}/.agents/skills/dbflow-build/SKILL.md")"
assert_no_path "a file left over in a skill is gone" "${p}" ".agents/skills/dbflow-build/old.md"
assert_eq "another skill in the same folder stays" "mine" "$(cat "${p}/.agents/skills/my-own-skill/SKILL.md")"

echo "# the routing block"

p="$(make_project)"
setup "${p}" --agents codex > /dev/null
assert_eq "codex creates AGENTS.md with the routing block" "1" "$(block_count "${p}/AGENTS.md")"
assert_no_path "codex leaves CLAUDE.md alone" "${p}" "CLAUDE.md"
for skill in "${SKILLS[@]}"; do
  assert_contains "the routing block names ${skill}" "${skill}" "$(cat "${p}/AGENTS.md")"
done

p="$(make_project)"
setup "${p}" --agents claude > /dev/null
assert_eq "claude creates CLAUDE.md with the routing block" "1" "$(block_count "${p}/CLAUDE.md")"
assert_no_path "claude leaves AGENTS.md alone" "${p}" "AGENTS.md"

p="$(make_project)"
printf '# My project\n\nOur own rules.\n' > "${p}/AGENTS.md"
setup "${p}" --agents codex > /dev/null
setup "${p}" --agents codex > /dev/null
assert_eq "running it again keeps one routing block" "1" "$(block_count "${p}/AGENTS.md")"
assert_contains "the user's own lines stay" "Our own rules." "$(cat "${p}/AGENTS.md")"
assert_eq "the user's lines come first" "# My project" "$(head -n 1 "${p}/AGENTS.md")"

p="$(make_project)"
printf '# Rules\n\n<!-- dbFlow:BEGIN exec-sql -->\nold exec-sql block\n<!-- dbFlow:END exec-sql -->\n\nafter\n' > "${p}/AGENTS.md"
setup "${p}" --agents codex > /dev/null
assert_not_contains "the block of an earlier dbFlow is replaced" "old exec-sql block" "$(cat "${p}/AGENTS.md")"
assert_eq "it is replaced by one routing block" "1" "$(block_count "${p}/AGENTS.md")"
assert_contains "lines after the earlier block stay" "after" "$(cat "${p}/AGENTS.md")"

p="$(make_project)"
printf '# Rules\n' > "${p}/AGENTS.md"
ln -s AGENTS.md "${p}/CLAUDE.md"
setup "${p}" --agents claude,codex > /dev/null
assert_eq "CLAUDE.md -> AGENTS.md gets the routing block once" "1" "$(block_count "${p}/AGENTS.md")"
if [[ -L "${p}/CLAUDE.md" ]]; then pass "CLAUDE.md stays a symlink"; else fail "CLAUDE.md stays a symlink"; fi

p="$(make_project)"
printf '# Rules\n' > "${p}/CLAUDE.md"
ln -s CLAUDE.md "${p}/AGENTS.md"
setup "${p}" --agents claude > /dev/null
assert_eq "claude writes the block once when AGENTS.md -> CLAUDE.md" "1" "$(block_count "${p}/CLAUDE.md")"
if [[ -L "${p}/AGENTS.md" ]]; then pass "AGENTS.md stays a symlink"; else fail "AGENTS.md stays a symlink"; fi

echo "# build.sh and exec-sql.sh warn on a stale copy, apply.sh doesn't"

# run_script <project> <script> <args...>: runs a dbFlow script in the project
run_script() {
  local project=$1 script=$2; shift 2
  run_bounded 20 bash -c "cd '${project}' && bash .dbFlow/${script} $* < /dev/null"
}

# make_stale <project> <dir> <skill>: the installed copy carries another version
make_stale() {
  sed -i.bak 's/^  dbflow-version: .*/  dbflow-version: "3.9.0"/' "$1/$2/$3/SKILL.md" && rm -f "$1/$2/$3/SKILL.md.bak"
}

p="$(make_project)"
setup "${p}" --agents claude,codex > /dev/null
out="$(run_script "${p}" exec-sql.sh app "select 1 from dual;")"
assert_not_contains "exec-sql.sh: no warning when the copies are current" "setup.sh --agents" "${out}"
out="$(run_script "${p}" build.sh --help)"
assert_not_contains "build.sh: no warning when the copies are current" "setup.sh --agents" "${out}"

make_stale "${p}" ".agents/skills" "dbflow-build"
out="$(run_script "${p}" exec-sql.sh app "select 1 from dual;")"
assert_contains "exec-sql.sh warns on a stale copy, naming setup.sh --agents" "setup.sh --agents" "${out}"
assert_contains "the warning names the stale copy" ".agents/skills/dbflow-build" "${out}"
assert_not_contains "the warning leaves current copies out" ".claude/skills/dbflow-build" "${out}"
out="$(run_script "${p}" build.sh --help)"
assert_contains "build.sh warns on a stale copy, naming setup.sh --agents" "setup.sh --agents" "${out}"
out="$(run_script "${p}" apply.sh --help)"
assert_not_contains "apply.sh doesn't warn on a stale copy" "setup.sh --agents" "${out}"

p="$(make_project)"
out="$(run_script "${p}" build.sh --help)"
assert_not_contains "build.sh: no warning without installed skills" "setup.sh --agents" "${out}"

echo "# setup.sh --agents with an empty skills folder in the submodule"

# a .dbFlow whose docs/agents/skills/ exists but is empty
p="$(mktemp -d "${WORK}/project.XXXXXX")"
mkdir -p "${p}/.dbFlow/docs/agents/skills"
for f in setup.sh lib.sh; do ln -s "${DBFLOW_DIR}/${f}" "${p}/.dbFlow/${f}"; done
ln -s "${DBFLOW_DIR}/docs/agents/routing-block.md" "${p}/.dbFlow/docs/agents/routing-block.md"
out="$(setup "${p}" --agents claude)"
assert_contains "an empty skills folder stops setup.sh --agents" "rc=1" "${out}"
assert_contains "and names the empty folder" "No agent skills in .dbFlow/docs/agents/skills" "${out}"
assert_not_contains "without a cp error" "cp:" "${out}"

echo "# agent_skill_version reads dbflow-version at any indentation"

# skill_version <frontmatter line>: agent_skill_version of a SKILL.md with it
skill_version() {
  printf -- '---\nname: x\nmetadata:\n%s\n---\n' "$1" > "${WORK}/SKILL.md"
  bash -c "source '${DBFLOW_DIR}/lib.sh'; agent_skill_version '${WORK}/SKILL.md'" 2>/dev/null
}
assert_eq "two spaces, quoted" "4.0.0" "$(skill_version '  dbflow-version: "4.0.0"')"
assert_eq "four spaces, quoted" "4.0.0" "$(skill_version '    dbflow-version: "4.0.0"')"
assert_eq "a tab, unquoted" "4.0.0" "$(skill_version "$(printf '\tdbflow-version: 4.0.0')")"
assert_eq "single quotes" "4.0.0" "$(skill_version "  dbflow-version: '4.0.0'")"
assert_eq "no version line: nothing" "" "$(skill_version '  other: 1')"

echo "# the skills in the submodule"

skills_dir="${DBFLOW_DIR}/docs/agents/skills"
assert_eq "the submodule holds exactly the three skills" "dbflow-apply dbflow-build dbflow-exec-sql" \
  "$(cd "${skills_dir}" && ls -d */ | tr -d '/' | LC_ALL=C sort | tr '\n' ' ' | sed 's/ $//')"

# the version of the newest CHANGELOG entry, "## [4.0.0 - unreleased]" -> 4.0.0
changelog_version="$(sed -n 's/^## \[\([0-9][0-9.]*\).*/\1/p' "${DBFLOW_DIR}/CHANGELOG.md" | head -n 1)"
for skill in "${SKILLS[@]}"; do
  file="${skills_dir}/${skill}/SKILL.md"
  assert_eq "${skill}: the frontmatter names the skill" "name: ${skill}" "$(sed -n '2p' "${file}")"
  assert_contains "${skill}: the frontmatter has a description" "description: " "$(sed -n '/^---$/,/^---$/p' "${file}")"
  assert_contains "${skill}: carries the dbFlow version of the newest CHANGELOG entry" \
    "dbflow-version: \"${changelog_version}\"" "$(sed -n '/^---$/,/^---$/p' "${file}")"
  assert_contains "${skill}: points to .dbFlow/docs for details" ".dbFlow/docs/" "$(cat "${file}")"
done

# the guardrails, worded as decided in #61
apply_skill="$(tr '\n' ' ' < "${skills_dir}/dbflow-apply/SKILL.md")"
assert_contains "dbflow-apply: only the development DB in the project's own apply.env" \
  "Deploy only to the development database in the project's own \`apply.env\`" "${apply_skill}"
assert_contains "dbflow-apply: any other instance needs an explicit go-ahead" \
  "Any other instance" "${apply_skill}"
assert_contains "dbflow-apply: needs the user's explicit go-ahead first" \
  "needs the user's explicit go-ahead first" "${apply_skill}"
assert_contains "dbflow-apply: --init with CLEAR_SCHEMA_ON_INIT=YES needs a go-ahead, even on development" \
  "\`--init\` with \`CLEAR_SCHEMA_ON_INIT=YES\` drops every object in the project's schemas. It needs the user's explicit go-ahead first, even on development." "${apply_skill}"

build_skill="$(tr '\n' ' ' < "${skills_dir}/dbflow-build/SKILL.md")"
assert_contains "dbflow-build: build.sh and --listfiles are free to run" \
  "\`build.sh\` and \`build.sh --listfiles\` are free to run." "${build_skill}"
assert_contains "dbflow-build: release.sh only after a go-ahead naming source, target and version" \
  "\`release.sh\` runs only after the user's explicit go-ahead for this specific run, naming source branch, target branch and version." "${build_skill}"
assert_contains "dbflow-build: shows what it would do first (list.sh)" "./.dbFlow/list.sh" "${build_skill}"
assert_contains "dbflow-build: never picks the version itself" \
  "never pick or calculate one yourself" "${build_skill}"

echo
echo "${passes} passed, ${failures} failed"
[[ ${failures} -eq 0 ]]
