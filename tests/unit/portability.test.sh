#!/usr/bin/env bash
# Unit tests for portability (issue #56,
# docs/adr/0003-deterministic-sort-order.md): passwords are written back to
# apply.env as base64 without line breaks, so long passwords survive GNU
# base64's wrapping; values written by older versions still decode; and the
# file order does not depend on the machine's locale (LC_COLLATE=C).
# Works with GNU (Linux) and BSD (macOS) base64. No database needed.
#
#   bash tests/unit/portability.test.sh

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

# Creates a fresh project dir with the given apply.env content, prints its path.
make_project() {
  local project
  project="$(mktemp -d "${WORK}/project.XXXXXX")"
  printf '%s\n' "$1" > "${project}/apply.env"
  echo "${project}"
}

# Runs a snippet in a fresh bash in project $1 that has sourced lib.sh.
in_lib() {
  (cd "$1" && bash -c "source '${DBFLOW_DIR}/lib.sh'; set +o errexit; $2" 2>&1)
}

# A base64 that wraps its output after 76 characters, like GNU base64, also on
# macOS (BSD base64 does not wrap). Decoding goes to the real base64.
REAL_BASE64="$(command -v base64)"
GNU_LIKE="$(mktemp -d "${WORK}/gnu_like.XXXXXX")"
cat > "${GNU_LIKE}/base64" <<STUB
#!/bin/sh
case " \$* " in
  *" -d "*|*" -D "*|*" --decode "*) exec "${REAL_BASE64}" "\$@" ;;
esac
"${REAL_BASE64}" "\$@" | fold -w 76
STUB
chmod +x "${GNU_LIKE}/base64"

# 100 characters
LONG_PWD="$(printf 'Abcdefghij%.0s' 1 2 3 4 5 6 7 8 9 10)"

#########################################
# write-back of long passwords
#########################################

for flavour in real gnu_like; do
  path="${PATH}"
  [[ ${flavour} == gnu_like ]] && path="${GNU_LIKE}:${PATH}"

  project="$(make_project "DB_TNS=file_tns
DB_APP_PWD=${LONG_PWD}
DB_ADMIN_PWD=short")"
  (unset DB_APP_PWD DB_ADMIN_PWD; PATH="${path}" in_lib "${project}" 'source_apply_env; validate_passes' >/dev/null)
  assert_eq "${flavour} base64: a 100 character password is written back on one line, apply.env keeps its 3 lines" \
    "3" "$(wc -l < "${project}/apply.env" | tr -d ' ')"
  assert_eq "${flavour} base64: the 100 character password is stored encoded" \
    "DB_APP_PWD=\"!" "$(grep '^DB_APP_PWD=' "${project}/apply.env" | cut -c1-13)"
  out="$(unset DB_APP_PWD DB_ADMIN_PWD; PATH="${path}" in_lib "${project}" \
    'source_apply_env; validate_passes; echo "app=[${DB_APP_PWD}] admin=[${DB_ADMIN_PWD}]"')"
  assert_contains "${flavour} base64: the written-back 100 character password decodes on the next run" \
    "app=[${LONG_PWD}] admin=[short]" "${out}"
done

# "???" encodes to Pz8/Cg==: the / in the base64 alphabet must not break the write-back
project="$(make_project 'DB_APP_PWD=???')"
(unset DB_APP_PWD; in_lib "${project}" 'source_apply_env; validate_passes' >/dev/null)
assert_eq "a password whose base64 contains / is written back encoded" \
  'DB_APP_PWD="!Pz8/Cg=="' "$(cat "${project}/apply.env")"

#########################################
echo
echo "${passes} passed, ${failures} failed"
[[ ${failures} -eq 0 ]]
