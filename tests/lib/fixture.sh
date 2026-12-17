#!/usr/bin/env bash
# Stub fixture renderer of the Docker test harness (#70). The real fixtures,
# their renderer and checks.sql come with #65, which replaces this file and
# tests/fixtures/; tests/lib/case.sh only uses the three functions below.
#
# A fixture version (tests/fixtures/v1, v2) is a complete snapshot, written
# once in three parts: data/, logic/ and app/. Each part is a dbFlow schema
# folder tree (tables/, sources/packages/, views/, ...) and goes into the
# schema folder its project mode uses:
#
#   SINGLE  data, logic, app -> db/<project>
#   MULTI   data -> db/<project>_data, logic -> db/<project>_logic, app -> db/<project>_app
#   FLEX    data, logic, app -> db/<project>_app
#
# Sourced by tests/lib/case.sh.

FIXTURES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../fixtures" && pwd)"

# fixture_schemas <mode> <project> : prints the data, logic and app schema folder
fixture_schemas() {
  local mode=$1 project=$2
  case "${mode}" in
    SINGLE) echo "${project} ${project} ${project}" ;;
    MULTI)  echo "${project}_data ${project}_logic ${project}_app" ;;
    FLEX)   echo "${project}_app ${project}_app ${project}_app" ;;
    *)      echo "fixture_schemas: unknown project mode ${mode}" >&2; return 1 ;;
  esac
}

# fixture_render <version> <mode> <project> <project-dir> : replaces the
# fixture files in the project's schema folders with those of <version>
fixture_render() {
  local version=$1 mode=$2 project=$3 dir=$4 list part schema i
  local -a parts=(data logic app) schemas
  list="$(fixture_schemas "${mode}" "${project}")" || return 1
  read -r -a schemas <<< "${list}"
  [[ -d "${FIXTURES_DIR}/${version}" ]] || { echo "fixture_render: no fixture ${version}" >&2; return 1; }

  # a complete snapshot: what is missing from <version> counts as deleted
  for schema in $(printf '%s\n' "${schemas[@]}" | sort -u); do
    find "${dir}/db/${schema}" -type f ! -path '*/.hooks/*' -delete
  done
  for i in 0 1 2; do
    part=${parts[i]}
    schema=${schemas[i]}
    [[ -d "${FIXTURES_DIR}/${version}/${part}" ]] || continue
    cp -R "${FIXTURES_DIR}/${version}/${part}/." "${dir}/db/${schema}/"
  done
}

# fixture_checks <version> : path of the version's checks.sql, which takes the
# data, logic and app schema as its arguments
fixture_checks() {
  echo "${FIXTURES_DIR}/$1/checks.sql"
}
