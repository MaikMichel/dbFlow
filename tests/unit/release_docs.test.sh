#!/usr/bin/env bash
# Structural tests for the release documentation (issue #60, decisions on #46):
# the mkdocs nav, the topics each page must hold, no maintainer-only commands
# in the user docs, the rest_compile Client contract linked at the release tag,
# and the CHANGELOG without the never-tagged 3.3.2 heading. They read files
# only; `mkdocs build --strict` (see mkdocs.sh) checks the links.
#
#   bash tests/unit/release_docs.test.sh

DBFLOW_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
DOCS="${DBFLOW_DIR}/docs"
RELEASE_TAG="4.0.0"

failures=0
passes=0

pass() { passes=$((passes + 1)); echo "ok   - $1"; }
fail() { failures=$((failures + 1)); echo "FAIL - $1"; if [[ -n "${2:-}" ]]; then echo "       $2"; fi; }

assert_true() {
  local name=$1; shift
  if "$@"; then pass "${name}"; else fail "${name}"; fi
}

file_has() { [[ -f "$1" ]] && grep -Eq -- "$2" "$1"; }
file_lacks() { [[ -f "$1" ]] && ! grep -Eq -- "$2" "$1"; }

# The patterns appear in the file in this order (each on its own line).
in_order() {
  local file=$1; shift
  local prev=0 pattern line
  [[ -f "${file}" ]] || { echo "       missing file: ${file}"; return 1; }
  for pattern in "$@"; do
    line=$(grep -En -- "${pattern}" "${file}" | head -1 | cut -d: -f1)
    if [[ -z "${line}" ]]; then echo "       missing: ${pattern}"; return 1; fi
    if (( line <= prev )); then echo "       out of order: ${pattern}"; return 1; fi
    prev=${line}
  done
}

# Lines of the user docs (docs/*.md, the ADRs and agent skills excluded) that match.
user_docs_matching() { grep -EHn -- "$1" "${DOCS}"/*.md || true; }

# --- nav -----------------------------------------------------------------
assert_true "nav: Start, Concept, Tutorials, Guides, Reference" in_order "${DBFLOW_DIR}/mkdocs.yml" \
  '^ *- Start: start\.md' \
  '^ *- Concept: concept\.md' \
  '^ *- Tutorials:' \
  '^ *- Guides:' \
  '^ *- Setup: setup\.md' \
  '^ *- How to deploy: deployment\.md' \
  '^ *- REST mode: rest-mode\.md' \
  '^ *- Features: features\.md' \
  '^ *- Reference:' \
  '^ *- Configuration: configuration\.md' \
  '^ *- FAQ: faq\.md' \
  '^ *- Migrating: migrating\.md'

# --- tutorials: every page is in the nav and on the overview ---------------
for page in "${DOCS}"/tutorial-*.md; do
  page=$(basename "${page}")
  assert_true "nav: lists ${page}" file_has "${DBFLOW_DIR}/mkdocs.yml" ": ${page/./\\.}\$"
  assert_true "tutorial.md: links ${page}" file_has "${DOCS}/tutorial.md" "\\(${page/./\\.}\\)"
done

# --- configuration.md ----------------------------------------------------
CONF="${DOCS}/configuration.md"
assert_true "configuration.md: build.env and apply.env sections" in_order "${CONF}" '^## build\.env' '^## apply\.env'
for var in PROJECT_MODE BUILD_BRANCH EXCLUDE_SCAN_DB_PATHES EXCLUDE_EXEC_DB_PATHES CONN_MODE DB_TNS DB_APP_USER \
           CLEAR_SCHEMA_ON_INIT APP_OFFSET APP_ID_MAP APEX_WORKSPACE REST_SQL_URL REST_CLIENT_TOKEN REST_USES_OAUTH \
           REST_OAUTH_TOKEN_URL REST_OAUTH_BASIC_B64 REST_PROXY REST_ALLOW_HTTP DBFLOW_JENKINS; do
  assert_true "configuration.md: lists ${var}" file_has "${CONF}" "^\| \`${var}"
done

# --- rest-mode.md, in the order decided on #46 ---------------------------
REST="${DOCS}/rest-mode.md"
assert_true "rest-mode.md: the eleven topics in order" in_order "${REST}" \
  '^## What REST mode is' \
  '^## Requirements' \
  '^## Installing rest_compile' \
  '^## OAuth mode or token-only mode' \
  '^## Configuring apply\.env' \
  '^## Proxies and CDNs' \
  '^## What a REST deployment does' \
  '^## Upgrading rest_compile' \
  '^## Rotating the client token' \
  '^## Secure operation' \
  '^## Troubleshooting'
assert_true "rest-mode.md: names the refresh command" file_has "${REST}" 'setup\.sh --refresh-rest-setup'
assert_true "rest-mode.md: SINGLE only" file_has "${REST}" 'SINGLE'
assert_true "rest-mode.md: ORA-04068 after a rotation" file_has "${REST}" 'ORA-04068'

# --- rest_compile readme: the module and the Client contract --------------
README_RC="${DBFLOW_DIR}/scripts/setup/rest_compile/readme.md"
assert_true "rest_compile readme: keeps the Client contract" file_has "${README_RC}" '^## Client contract'
assert_true "rest_compile readme: links to the REST mode docs page" file_has "${README_RC}" 'maikmichel\.github\.io/dbFlow/rest-mode/'
assert_true "rest_compile readme: Secure operation moved to the docs" file_lacks "${README_RC}" '^## Secure operation'

# --- deployment.md -------------------------------------------------------
DEPL="${DOCS}/deployment.md"
assert_true "deployment.md: the new sections in place" in_order "${DEPL}" \
  '^## build' \
  '--onefile' \
  '^### Leaving out folders \{ #excluding-paths \}' \
  '^## apply' \
  '^#### Schema clearing' \
  '^## Running in CI' \
  '^## APEX import targets'
assert_true "deployment.md: no 'APEX targets over SQLNET' any more" file_lacks "${DEPL}" 'APEX targets over SQLNET'

# --- setup.md / start.md -------------------------------------------------
assert_true "start.md links to the Requirements in setup.md" file_has "${DOCS}/start.md" '\(setup\.md#requirements\)'

# --- concept.md: the folder order is the one of define_folders --------------
CONC="${DOCS}/concept.md"
# doc_order <mode> : the numbered folders below "#### <mode>" in concept.md
doc_order() { awk -v h="#### $1" '$0==h{f=1; next} /^##/{f=0} f' "${CONC}" | sed -n 's/^[0-9][0-9]*\. `\(.*\)`$/\1/p'; }
# code_order <mode> : what define_folders scans, for the branch ${branch}
define_folders_src="$(sed -n '/^function define_folders() {/,/^}/p' "${DBFLOW_DIR}/lib.sh")"
code_order() { ( eval "${define_folders_src}"; define_folders "$1" '${branch}'; printf '%s\n' "${SCAN_PATHES[@]}" ); }
for mode in init patch; do
  assert_true "concept.md: ${mode} lists the folders" test -n "$(doc_order "${mode}")"
  if [[ "$(doc_order "${mode}")" == "$(code_order "${mode}")" ]]; then pass "concept.md: the ${mode} order is the one of lib.sh"
  else fail "concept.md: the ${mode} order is the one of lib.sh" "$(diff <(doc_order "${mode}") <(code_order "${mode}"))"; fi
done
hits="$(user_docs_matching 'project[- ]types?([^)]|$)|(Single|Multi|Flex)(Schema|Mode)' | grep -v '#project-types' || true)"
if [[ -z "${hits}" ]]; then pass "user docs: say project mode"; else fail "user docs: say project mode" "${hits}"; fi

# --- migrating.md --------------------------------------------------------
MIGR="${DOCS}/migrating.md"
assert_true "migrating.md: Upgrading to 4.0.0 comes first" in_order "${MIGR}" '^## Upgrading to 4\.0\.0' '^## Basic adjustments'
assert_true "migrating.md: applies from any 3.3.x" file_has "${MIGR}" 'from any 3\.3\.x'
assert_true "migrating.md: dbFlux follows the SINGLE rule from 6.0.0 on" file_has "${MIGR}" 'dbFlux uses the same rule from version 6\.0\.0 on'
assert_true "migrating.md: the note for dbFlux 5.7.1 users is part of Upgrading to 4.0.0" \
  in_order "${MIGR}" '^### If you use dbFlux' '^## Basic adjustments'
assert_true "faq.md: dbFlux follows the SINGLE rule from 6.0.0 on" file_has "${DOCS}/faq.md" 'dbFlux follows the same rule from version 6\.0\.0 on'
assert_true "migrating.md: REST points link to the REST page" file_has "${MIGR}" '\(rest-mode\.md'
# new in 4.0.0 are only the schema-level pre/<mode> hooks (e0dee10); the
# global .hooks/pre/<mode> and db/.hooks/pre/<mode> ran in 3.3.1 already
assert_true "migrating.md: the new pre/<mode> hooks are the schema's own" \
  file_has "${MIGR}" 'db/<schema>/\.hooks/pre/init'
assert_true "migrating.md: no claim that the global .hooks/pre/<mode> are new" \
  file_lacks "${MIGR}" '^- Files in `\.hooks/pre/init`'

# --- features.md / README ------------------------------------------------
FEAT="${DOCS}/features.md"
assert_true "features.md: Working with coding agents" file_has "${FEAT}" '^## Working with coding agents'
assert_true "features.md: names setup.sh --agents and exec-sql.sh" in_order "${FEAT}" '^## Working with coding agents' 'exec-sql\.sh' 'setup\.sh --agents'
assert_true "features.md: says how to remove the skills by hand" file_has "${FEAT}" '^### Removing the agent skills'
assert_true "features.md: environment variables link to Running in CI" file_has "${FEAT}" '\(deployment\.md#running-in-ci\)'
assert_true "README: Codex / AGENTS is a link to the docs" file_has "${DBFLOW_DIR}/README.md" 'maikmichel\.github\.io/dbFlow/features/#working-with-coding-agents'
assert_true "README: no setup.sh --agents details left" file_lacks "${DBFLOW_DIR}/README.md" '\.claude/skills/'

# --- no maintainer-only commands in the user docs -------------------------
for cmd in 'tests/run\.sh' 'tests/unit/' 'tests/manual/' 'test_apex_targets' 'build_install\.sh' \
           'docker compose' 'gentest\.sh' 'mkdocs\.sh' 'bash -n \.dbFlow'; do
  hits="$(user_docs_matching "${cmd}")"
  if [[ -z "${hits}" ]]; then pass "user docs: no ${cmd}"; else fail "user docs: no ${cmd}" "${hits}"; fi
done

# --- relative links mkdocs does not recognize ------------------------------
hits="$(user_docs_matching '\]\(\.\./|\]: \.\./')"
if [[ -z "${hits}" ]]; then pass "user docs: links are .md file links"; else fail "user docs: links are .md file links" "${hits}"; fi

# --- the rest_compile Client contract is linked at the release tag ---------
links="$(grep -Eoh 'https://github\.com/[Mm]aik[Mm]ichel/dbFlow/(blob|tree)/[^/]+/scripts/setup/rest_compile[^) ]*' \
          "${DOCS}"/*.md "${DBFLOW_DIR}/README.md" 2>/dev/null)"
assert_true "docs link the Client contract" grep -q 'readme\.md#client-contract' <<<"${links}"
off_tag="$(grep -Ev "/(blob|tree)/${RELEASE_TAG}/" <<<"${links}" | grep -v '^$' || true)"
if [[ -z "${off_tag}" ]]; then pass "rest_compile links point at the ${RELEASE_TAG} tag"; else fail "rest_compile links point at the ${RELEASE_TAG} tag" "${off_tag}"; fi

# --- CHANGELOG -----------------------------------------------------------
CHL="${DBFLOW_DIR}/CHANGELOG.md"
assert_true "CHANGELOG: no 3.3.2 heading" file_lacks "${CHL}" '^## \[3\.3\.2'
section_400() { awk '/^## \[4\.0\.0/{f=1; next} /^## \[/{f=0} f' "${CHL}"; }
assert_true "CHANGELOG: the #30 fix is in 4.0.0, right after the #34 fix" \
  bash -c "$(declare -f section_400); CHL='${CHL}'; section_400 | grep -A1 -E '^- Fix: .*flashback.*#34\$' | grep -qE '^- Fix: Looking for folder changes after extracting the tarball #30\$'"
for item in 'CLEAR_SCHEMA_ON_INIT=YES' 'DB_APP_USER' 'genchlog\.sh' 'setup\.sh -g'; do
  assert_true "CHANGELOG: a Breaking line on ${item} links to migrating.md" \
    bash -c "$(declare -f section_400); CHL='${CHL}'; section_400 | grep -E '^- Breaking:' | grep -- '${item}' | grep -q 'docs/migrating\.md'"
done

# --- docs.yml installs mkdocs-material once, through mkdocs.sh ------------
WF="${DBFLOW_DIR}/.github/workflows/docs.yml"
assert_true "docs.yml: no pip install of its own" file_lacks "${WF}" 'pip install'
assert_true "docs.yml: both jobs install through ./mkdocs.sh --pip-install" \
  test "$(grep -c 'run: \./mkdocs\.sh --pip-install$' "${WF}")" -eq 2
pinned="$(sed -n 's/^MKDOCS_MATERIAL_VERSION=//p' "${DBFLOW_DIR}/mkdocs.sh")"
stub="$(mktemp -d)"
printf '#!/bin/sh\necho "pip $*"\n' > "${stub}/pip"
chmod +x "${stub}/pip"
assert_true "mkdocs.sh --pip-install installs the pinned mkdocs-material, without Docker" \
  test "$(PATH="${stub}:${PATH}" bash "${DBFLOW_DIR}/mkdocs.sh" --pip-install)" == "pip install mkdocs-material==${pinned}"
rm -rf "${stub}"

echo
echo "${passes} passed, ${failures} failed"
[[ ${failures} -eq 0 ]]
