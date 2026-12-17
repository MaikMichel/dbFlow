#!/usr/bin/env bash
# Stub fixture renderer of the Docker test harness (#70). The real fixtures,
# their renderer and checks.sql come with #65, which replaces this file and
# tests/fixtures/; tests/lib/case.sh only uses FIXTURE_APP_ID and the three
# functions below.
#
# A fixture version (tests/fixtures/v1, v2) is a complete snapshot, written
# once in three parts: data/, logic/ and app/. Each part is a dbFlow schema
# folder tree (tables/, sources/packages/, views/, ...) and goes into the
# schema folder the case's SCHEMAS names (tests/cases/*.env):
#
#   SCHEMAS=<data>,<logic>,<app>   data -> db/<data>, logic -> db/<logic>, app -> db/<app>
#   SCHEMAS=<schema>               data, logic, app -> db/<schema>
#
# Sourced by tests/lib/case.sh.

FIXTURES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../fixtures" && pwd)"

# source id of the fixture's APEX app: each case maps it to its own APP_ID
# (APP_ID_MAP), as the cases share one DB. The stub has no app yet; #65's does.
# shellcheck disable=SC2034 # used by tests/lib/case.sh
FIXTURE_APP_ID=100

# fixture_schemas <schemas> : prints the data, logic and app schema folder of
# a SCHEMAS value
fixture_schemas() {
  local IFS=,
  local -a names
  read -r -a names <<< "$1"
  case ${#names[@]} in
    1) echo "${names[0]} ${names[0]} ${names[0]}" ;;
    3) echo "${names[0]} ${names[1]} ${names[2]}" ;;
    *) echo "fixture_schemas: SCHEMAS '$1' names neither one nor three schemas" >&2; return 1 ;;
  esac
}

# fixture_render <version> <schemas> <project-dir> : replaces the fixture
# files in the project's schema folders with those of <version>; every schema
# folder must exist already (dbFlow generated it)
fixture_render() {
  local version=$1 dir=$3 list part schema i
  local -a parts=(data logic app) schemas
  list="$(fixture_schemas "$2")" || return 1
  read -r -a schemas <<< "${list}"
  [[ -d "${FIXTURES_DIR}/${version}" ]] || { echo "fixture_render: no fixture ${version}" >&2; return 1; }
  for schema in "${schemas[@]}"; do
    [[ -d "${dir}/db/${schema}" ]] || { echo "fixture_render: the project has no schema folder db/${schema}" >&2; return 1; }
  done

  # a complete snapshot: what is missing from <version> counts as deleted
  for schema in $(printf '%s\n' "${schemas[@]}" | sort -u); do
    find "${dir}/db/${schema}" -type f ! -path '*/.hooks/*' -delete
  done
  for i in 0 1 2; do
    part=${parts[i]}
    schema=${schemas[i]}
    [[ -d "${FIXTURES_DIR}/${version}/${part}" ]] || continue
    cp -R "${FIXTURES_DIR}/${version}/${part}/." "${dir}/db/${schema}/" || return 1
  done
}

# fixture_checks <version> : path of the version's checks.sql, which takes the
# data, logic and app schema as its arguments
fixture_checks() {
  echo "${FIXTURES_DIR}/$1/checks.sql"
}
