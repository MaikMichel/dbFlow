#!/usr/bin/env bash
# Fixture renderer of the Docker test harness (#65; GLOSSARY.md: Fixture).
# Sourced by tests/lib/case.sh (and the hosted run); needs case_value from
# tests/lib/common.sh, which it sources itself.
#
# A fixture version (tests/fixtures/v1, v2) is written once, against the data,
# logic and app parts of a project, and rendered into the layout of a test
# case's PROJECT_MODE. Each version is a complete snapshot.
#
# CONVENTION FOR FIXTURE AUTHORS
#
# Where a file goes (its part is the token folder it sits in):
#
#   tests/fixtures/<v>/
#     checks.sql              never copied into the project
#     patch_log.expect        never copied: what the apply log of the patch to
#                             this version must show (tests/lib/deploy_log.sh)
#     db/__DATA__/...         data part: a dbFlow schema folder tree
#     db/__LOGIC__/...        logic part
#     db/__APP__/...          app part (database objects of the app schema)
#     apex/f__APPID__/...     the APEX app (split export), always the app part
#     rest/modules/<m>/<m>.module.sql, rest/access/{roles,privileges}/...
#                             the REST modules, always the app part
#
#   apex/ and rest/ are written in the SINGLE/MULTI layout above; in FLEX the
#   renderer moves them to apex/<app schema>/<ws>/f<APP_ID>/ and
#   rest/<app schema>/. Only db/, apex/, rest/, checks.sql and
#   patch_log.expect may be at the top of a version, anything else fails the
#   render; db/_setup may not be
#   used (it belongs to the generated project).
#
# Tokens, in paths and in file content:
#
#   token       path                          content
#   __DATA__    folder of the data part       data schema, UPPERCASE
#   __LOGIC__   folder of the logic part      logic schema, UPPERCASE
#   __APP__     folder of the app part        app schema, UPPERCASE
#   __WS__      WORKSPACE as in the case      WORKSPACE, UPPERCASE
#   __APPID__   APP_ID of the case            APP_ID
#
#   mode    folders data / logic / app        schemas data / logic / app
#   SINGLE  p / p / p                         DB_APP_USER (ADR 0007: the folder is a label)
#   MULTI   p_data / p_logic / p_app          p_data / p_logic / p_app
#   FLEX    01_p_data / 01_p_data / 02_p_app  p_data / p_data / p_app
#   (p = PROJECT of the case file)
#
#   Qualify every reference to another part with its owner token
#   (select ... from __DATA__.t_item); never write a schema, workspace or app
#   id literally. APP_ID comes from cases/<case>.env, APP_ID_MAP is not used.
#
# Cross-schema grants: one grant per line, owner-qualified, the grantee a token:
#
#   grant select on __DATA__.t_item to __LOGIC__;
#
#   When the owner and the grantee are the same schema (SINGLE: always; FLEX:
#   data and logic), the renderer replaces the line with a comment, as Oracle
#   refuses a grant to oneself. A line matches when (case-insensitive)
#     ^\s*grant\s.*\son\s+__(DATA|LOGIC|APP)__\.\S+\s+to\s+__(DATA|LOGIC|APP)__\b
#   A grant written differently is left as it is.
#
# Two parts that share a folder (SINGLE: all; FLEX: data and logic) must not
# hold the same file (db/__DATA__/views/x.sql and db/__LOGIC__/views/x.sql):
# the render fails. Content is rendered line by line, so text files only.
#
# checks.sql is not rendered; case.sh runs it as the app schema, connected
# like dbFlow connects (ADR 0007: SINGLE as DB_APP_USER, MULTI and FLEX through
# DB_APP_USER as proxy), with the arguments
#   &1 data schema, &2 logic schema, &3 app schema, &4 APP_ID, &5 workspace
# (names as in the case file, lowercase; fixture_schemas gives the schemas).
# So it sees the data and logic parts through all_* views only as far as they
# are granted to the app part: grant every object it checks to __APP__.
#
# Rendering is a full snapshot of db/, apex/ and rest/: rsync --delete (or,
# without rsync, delete and copy) into the generated project, so a file
# missing from v2 is deleted. Nothing else in the project is touched: not
# .dbFlow, db/_setup, apply.env, build.env, static/, the depot or .git. The
# caller commits (case.sh: render, commit).

# shellcheck source=common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

FIXTURES_DIR=${FIXTURES_DIR:-"$(cd "$(dirname "${BASH_SOURCE[0]}")/../fixtures" && pwd)"}

# the top folders of a fixture version that go into the project
FIXTURE_CONTENT_DIRS=(db apex rest)

# fixture_layout <case-file> : prints the folders, then the schemas of the
# data, logic and app parts (six words)
fixture_layout() {
  local project mode user
  project="$(case_value "$1" PROJECT)"
  mode="$(case_value "$1" PROJECT_MODE)"
  case "${mode}" in
    SINGLE) user="$(case_value "$1" DB_APP_USER)"
            echo "${project} ${project} ${project} ${user} ${user} ${user}" ;;
    MULTI)  echo "${project}_data ${project}_logic ${project}_app ${project}_data ${project}_logic ${project}_app" ;;
    FLEX)   echo "01_${project}_data 01_${project}_data 02_${project}_app ${project}_data ${project}_data ${project}_app" ;;
    *) echo "fixture: unknown PROJECT_MODE '${mode}' in $1" >&2; return 1 ;;
  esac
}

# fixture_folders <case-file> : prints the schema folders of the data, logic
# and app parts
fixture_folders() {
  local layout
  layout="$(fixture_layout "$1")" || return 1
  echo "${layout}" | cut -d' ' -f1-3
}

# fixture_schemas <case-file> : prints the schemas of the data, logic and app
# parts
fixture_schemas() {
  local layout
  layout="$(fixture_layout "$1")" || return 1
  echo "${layout}" | cut -d' ' -f4-6
}

# fixture_replace_tokens <data> <logic> <app> <ws> <app-id> : stdin to stdout,
# each token replaced by its value (the token table: __DATA__ __LOGIC__
# __APP__ __WS__ __APPID__, in the order of the arguments), and a grant
# between two parts with the same value left out. Renders file content (the
# schemas, in uppercase) as well as paths (the folders).
fixture_replace_tokens() {
  LC_ALL=C awk -v d="$1" -v l="$2" -v a="$3" -v ws="$4" -v id="$5" '
    function part(token) {
      return tolower(substr(token, 3, length(token) - 4))
    }
    function value(token) {
      return token == "__DATA__" ? d : token == "__LOGIC__" ? l : a
    }
    {
      line = $0
      up = toupper(line)
      if (up ~ /^[[:space:]]*GRANT[[:space:]].*[[:space:]]ON[[:space:]]+__(DATA|LOGIC|APP)__\.[^[:space:]]+[[:space:]]+TO[[:space:]]+__(DATA|LOGIC|APP)__([^A-Z0-9_$#]|$)/) {
        match(up, /[[:space:]]ON[[:space:]]+__(DATA|LOGIC|APP)__\./)
        owner = substr(up, RSTART, RLENGTH); sub(/^[[:space:]]ON[[:space:]]+/, "", owner); sub(/\.$/, "", owner)
        match(up, /[[:space:]]TO[[:space:]]+__(DATA|LOGIC|APP)__/)
        grantee = substr(up, RSTART, RLENGTH); sub(/^[[:space:]]TO[[:space:]]+/, "", grantee)
        if (value(owner) == value(grantee)) {
          line = "-- fixture: grant left out, " part(owner) " and " part(grantee) " share the schema " value(owner) ": " line
        }
      }
      gsub(/__DATA__/, d, line)
      gsub(/__LOGIC__/, l, line)
      gsub(/__APP__/, a, line)
      gsub(/__WS__/, ws, line)
      gsub(/__APPID__/, id, line)
      print line
    }'
}

# fixture_check_version <version> : fails unless the version holds only what
# the convention allows at its top
fixture_check_version() {
  local src="${FIXTURES_DIR}/$1" entry
  [[ -d "${src}" ]] || { echo "fixture_render: no fixture $1 in ${FIXTURES_DIR}" >&2; return 1; }
  for entry in "${src}"/* "${src}"/.[!.]*; do
    [[ -e "${entry}" ]] || continue
    case "$(basename "${entry}")" in
      db|apex|rest|checks.sql|patch_log.expect) ;;
      *) echo "fixture_render: $1/$(basename "${entry}") is not db/, apex/, rest/, checks.sql or patch_log.expect" >&2; return 1 ;;
    esac
  done
  [[ ! -e "${src}/db/_setup" ]] || { echo "fixture_render: $1/db/_setup belongs to the generated project" >&2; return 1; }
}

# fixture_stage <version> <case-file> <stage> : writes the version, rendered
# for the case, into the empty folder <stage>
fixture_stage() {
  local version=$1 case_file=$2 stage=$3
  local src="${FIXTURES_DIR}/$1" mode ws up_ws app_id relocate rel target content_dir
  local -a layout schemas

  read -r -a layout <<< "$(fixture_layout "${case_file}")"
  [[ ${#layout[@]} -eq 6 ]] || return 1
  read -r -a schemas <<< "$(echo "${layout[3]} ${layout[4]} ${layout[5]}" | tr '[:lower:]' '[:upper:]')"
  mode="$(case_value "${case_file}" PROJECT_MODE)"
  ws="$(case_value "${case_file}" WORKSPACE)"
  app_id="$(case_value "${case_file}" APP_ID)"
  up_ws="$(echo "${ws}" | tr '[:lower:]' '[:upper:]')"
  [[ -n "${ws}" && "${app_id}" =~ ^[0-9]+$ ]] || { echo "fixture_render: ${case_file} needs WORKSPACE and a numeric APP_ID" >&2; return 1; }

  for content_dir in "${FIXTURE_CONTENT_DIRS[@]}"; do mkdir -p "${stage}/${content_dir}" || return 1; done

  # the fixture's files (.files) and, line by line, their paths in the project
  # (.targets): FLEX moves apex/ and rest/ below the app schema, then the
  # tokens are replaced by the folders
  relocate=""
  if [[ ${mode} == "FLEX" ]]; then
    relocate="s|^apex/|apex/${layout[5]}/${ws}/|;s|^rest/|rest/${layout[5]}/|"
  fi
  (cd "${src}" && find "${FIXTURE_CONTENT_DIRS[@]}" -type f 2> /dev/null) | LC_ALL=C sort > "${stage}.files"
  sed -e "${relocate}" "${stage}.files" |
    fixture_replace_tokens "${layout[0]}" "${layout[1]}" "${layout[2]}" "${ws}" "${app_id}" > "${stage}.targets" || return 1

  while IFS=$'\t' read -r rel target; do
    if [[ -e "${stage}/${target}" ]]; then
      echo "fixture_render: two files of ${version} render to ${target}" >&2
      return 1
    fi
    mkdir -p "$(dirname "${stage}/${target}")" &&
      fixture_replace_tokens "${schemas[0]}" "${schemas[1]}" "${schemas[2]}" "${up_ws}" "${app_id}" \
        < "${src}/${rel}" > "${stage}/${target}" || return 1
  done < <(paste "${stage}.files" "${stage}.targets")
}

# fixture_sync <stage> <project-dir> : makes db/, apex/ and rest/ of the
# project a copy of the stage's; what the stage lacks is deleted, db/_setup
# is kept
fixture_sync() {
  local stage=$1 dir=$2 content_dir
  for content_dir in "${FIXTURE_CONTENT_DIRS[@]}"; do
    mkdir -p "${dir}/${content_dir}" || return 1
    if [[ ${FIXTURE_NO_RSYNC:-NO} != "YES" ]] && command -v rsync > /dev/null 2>&1; then
      rsync -a --delete --exclude=/_setup "${stage}/${content_dir}/" "${dir}/${content_dir}/" || return 1
    else
      find "${dir}/${content_dir}" -mindepth 1 -maxdepth 1 ! -path "${dir}/db/_setup" -exec rm -rf {} + &&
        cp -R "${stage}/${content_dir}/." "${dir}/${content_dir}/" || return 1
    fi
  done
}

# fixture_render <version> <case-file> <project-dir> : replaces db/, apex/
# and rest/ of the project with the fixture version rendered for the case
fixture_render() {
  local version=$1 case_file=$2 dir=$3 stage rc
  fixture_check_version "${version}" || return 1
  [[ -d "${dir}" ]] || { echo "fixture_render: no project folder ${dir}" >&2; return 1; }
  stage="$(mktemp -d "${TMPDIR:-/tmp}/fixture_render.XXXXXX")" || return 1
  fixture_stage "${version}" "${case_file}" "${stage}" && fixture_sync "${stage}" "${dir}"
  rc=$?
  rm -rf "${stage}" "${stage}.files" "${stage}.targets"
  return "${rc}"
}

# fixture_gentest <version> <case-file> <project-dir> : the path coverage of
# gentest.sh (#66) in the project's rendered snapshot, before it is
# committed: --init --hooks for v1, --patch --hooks for the later versions.
# Each schema folder of the case gets created first: a FLEX app part without
# db/ files still needs its folder, which holds the coverage of its REST files.
fixture_gentest() {
  local version=$1 case_file=$2 dir=$3 folders folder gentest_mode=patch
  folders="$(fixture_folders "${case_file}")" || return 1
  for folder in ${folders}; do
    mkdir -p "${dir}/db/${folder}" || return 1
  done
  [[ ${version} != "v1" ]] || gentest_mode=init
  (cd "${dir}" && bash .dbFlow/gentest.sh "--${gentest_mode}" --hooks < /dev/null)
}

# fixture_checks <version> : path of the version's checks.sql
fixture_checks() {
  echo "${FIXTURES_DIR}/$1/checks.sql"
}

# fixture_patch_log_expect <version> : path of the version's patch_log.expect,
# the facts the apply log of the patch to it must show (tests/lib/deploy_log.sh)
fixture_patch_log_expect() {
  echo "${FIXTURES_DIR}/$1/patch_log.expect"
}
