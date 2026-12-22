#!/usr/bin/env bash
# Unit tests for the hook copy of a patch build (issue #129): build.sh copies
# the .hooks folder of each schema and the project-wide .hooks folder into the
# patch target through copy_hooks in lib.sh. A missing .hooks folder is
# skipped without an error, an existing one is copied with its relative path,
# on macOS (rsync -Rr) and on Linux (cp --parents). Runs under errexit, as
# build.sh does. Works with GNU (Linux) and BSD (macOS) tools. No database
# needed.
#
# Coverage limits: on macOS only the rsync branch runs, since BSD cp has no
# --parents. On Linux both branches run, the macOS one through a uname stub,
# but only when rsync is installed; otherwise it is skipped with an info line.
#
#   bash tests/unit/patch_hooks.test.sh

DBFLOW_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT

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

# A project with schemas hr (with .hooks) and app (without .hooks), and no
# project-wide .hooks folder. Prints its path.
make_project() {
  local project
  project="$(mktemp -d "${WORK}/project.XXXXXX")"
  mkdir -p "${project}/db/hr/.hooks/pre" "${project}/db/app/tables"
  echo "-- hr pre hook" > "${project}/db/hr/.hooks/pre/init.sql"
  echo "${project}"
}

# Runs copy_hooks in project $1 under errexit, as build.sh does: sourcepath is
# ".", the target is a folder inside the project. Prints the output and the
# exit code.
run_copy_hooks() {
  (cd "$1" && bash -c "source '${DBFLOW_DIR}/lib.sh'; mkdir -p target; copy_hooks . target hr app; echo \"done\"" 2>&1; echo "exit=[$?]")
}

# uname stub to run the macOS branch elsewhere (needs rsync)
DARWIN="$(mktemp -d "${WORK}/darwin.XXXXXX")"
printf '#!/bin/sh\necho Darwin\n' > "${DARWIN}/uname"
chmod +x "${DARWIN}/uname"

flavours=(native)
if [[ "$(uname)" != "Darwin" ]]; then
  if command -v rsync >/dev/null; then
    flavours+=(darwin)
  else
    echo "info - rsync not installed, the macOS (rsync) branch is skipped"
  fi
fi

for flavour in "${flavours[@]}"; do
  path="${PATH}"
  [[ ${flavour} == darwin ]] && path="${DARWIN}:${PATH}"

  # a schema without .hooks and no project-wide .hooks
  project="$(make_project)"
  out="$(PATH="${path}" run_copy_hooks "${project}")"
  assert_contains "${flavour}: missing .hooks folders are skipped, the build goes on" "done" "${out}"
  assert_contains "${flavour}: missing .hooks folders: exit 0" "exit=[0]" "${out}"
  assert_eq "${flavour}: an existing schema .hooks folder is copied with its relative path" \
    "-- hr pre hook" "$(cat "${project}/target/db/hr/.hooks/pre/init.sql" 2>/dev/null)"
  if [[ -e "${project}/target/db/app/.hooks" ]]; then fail "${flavour}: no .hooks folder is made up for a schema without one"; else pass "${flavour}: no .hooks folder is made up for a schema without one"; fi
  if [[ -e "${project}/target/.hooks" ]]; then fail "${flavour}: no project-wide .hooks folder is made up"; else pass "${flavour}: no project-wide .hooks folder is made up"; fi

  # an existing project-wide .hooks folder is copied
  project="$(make_project)"
  mkdir -p "${project}/.hooks/post"
  echo "-- project post hook" > "${project}/.hooks/post/done.sql"
  out="$(PATH="${path}" run_copy_hooks "${project}")"
  assert_contains "${flavour}: with a project-wide .hooks folder: exit 0" "exit=[0]" "${out}"
  assert_eq "${flavour}: an existing project-wide .hooks folder is copied with its relative path" \
    "-- project post hook" "$(cat "${project}/target/.hooks/post/done.sql" 2>/dev/null)"
done

# build.sh copies the hooks through copy_hooks, so these tests cover the build
assert_eq "build.sh copies the hooks with copy_hooks" \
  "1" "$(grep -c 'copy_hooks "${sourcepath}" "${targetpath}" "${SCHEMAS\[@\]}"' "${DBFLOW_DIR}/build.sh")"

#########################################
echo
echo "${passes} passed, ${failures} failed"
[[ ${failures} -eq 0 ]]
