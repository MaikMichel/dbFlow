#!/usr/bin/env bash
# Unit tests for portability (issues #56 and #93,
# docs/adr/0003-deterministic-sort-order.md): passwords are written back to
# apply.env as base64 without line breaks, so long passwords survive GNU
# base64's wrapping; a failing write-back leaves no apply.env.tmp behind;
# values written by older versions still decode; and the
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

assert_not_contains() {
  local name=$1 needle=$2 haystack=$3
  if [[ "${haystack}" != *"${needle}"* ]]; then pass "${name}"; else fail "${name}" "did not expect '${needle}' in: ${haystack}"; fi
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
# its `echo | base64`, a known-good value computed independently of lib.sh
unwrapped_long="QWJjZGVmZ2hpakFiY2RlZmdoaWpBYmNkZWZnaGlqQWJjZGVmZ2hpakFiY2RlZmdoaWpBYmNkZWZnaGlqQWJjZGVmZ2hpakFiY2RlZmdoaWpBYmNkZWZnaGlqQWJjZGVmZ2hpago="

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

# issue #93: base64 with / (ab?> -> YWI/Pgo=) and with + (x>>? -> eD4+Pwo=)
# is written back, decodes on the next run, and leaves no apply.env.tmp
for value in 'ab?>' 'x>>?'; do
  if [[ ${value} == 'ab?>' ]]; then enc='YWI/Pgo='; else enc='eD4+Pwo='; fi
  project="$(make_project "DB_TNS=file_tns
DB_APP_PWD='${value}'")"
  (unset DB_APP_PWD; in_lib "${project}" 'source_apply_env; validate_passes' >/dev/null)
  assert_eq "'${value}' is written back encoded as ${enc}" \
    "DB_APP_PWD=\"!${enc}\"" "$(grep '^DB_APP_PWD=' "${project}/apply.env")"
  out="$(unset DB_APP_PWD; in_lib "${project}" 'source_apply_env; validate_passes; printf "app=[%s]" "${DB_APP_PWD}"')"
  assert_contains "'${value}' decodes on the next run" "app=[${value}]" "${out}"
  if [[ -e "${project}/apply.env.tmp" ]]; then fail "'${value}': no apply.env.tmp is left behind"; else pass "'${value}': no apply.env.tmp is left behind"; fi
done

# a failing write (sed fails) leaves apply.env unchanged, no apply.env.tmp
# behind, and does not stop a script running under errexit.
# The sed stub fails only on ./apply.env (the write-back), other sed calls go
# to the real sed.
REAL_SED="$(command -v sed)"
FAILING_SED="$(mktemp -d "${WORK}/failing_sed.XXXXXX")"
cat > "${FAILING_SED}/sed" <<STUB
#!/bin/sh
case " \$* " in
  *" ./apply.env "*) echo "sed: simulated failure" >&2; exit 1 ;;
esac
exec "${REAL_SED}" "\$@"
STUB
chmod +x "${FAILING_SED}/sed"
project="$(make_project "DB_APP_PWD='ab?>'")"
# in_lib's body inlined: in_lib switches errexit off, this test needs the
# errexit that lib.sh sets
out="$(unset DB_APP_PWD; cd "${project}" && PATH="${FAILING_SED}:${PATH}" bash -c \
  "source '${DBFLOW_DIR}/lib.sh'; source_apply_env; validate_passes; echo \"went on, app=[\${DB_APP_PWD}]\"" 2>&1)"
assert_contains "a failing write does not stop a script under errexit" "went on, app=[ab?>]" "${out}"
assert_eq "a failing write leaves apply.env unchanged" "DB_APP_PWD='ab?>'" "$(cat "${project}/apply.env")"
if [[ -e "${project}/apply.env.tmp" ]]; then fail "a failing write leaves no apply.env.tmp behind"; else pass "a failing write leaves no apply.env.tmp behind"; fi

#########################################
# encode_pwd
#########################################

project="$(make_project 'DB_TNS=file_tns')"
for flavour in real gnu_like; do
  path="${PATH}"
  [[ ${flavour} == gnu_like ]] && path="${GNU_LIKE}:${PATH}"
  # known-good literals from `echo <value> | base64` (BSD and GNU agree)
  assert_eq "${flavour} base64: encode_pwd of an ordinary value matches echo | base64" \
    "c2VjcmV0Cg==" "$(PATH="${path}" in_lib "${project}" 'encode_pwd secret')"
  assert_eq "${flavour} base64: encode_pwd of a 100 character password is one line, same bytes as echo | base64" \
    "${unwrapped_long}" "$(PATH="${path}" in_lib "${project}" "encode_pwd '${LONG_PWD}'")"
done

# values echo would mangle: an option-like start and backslashes
for value in '-n' '-neverhood' '-e\\tx' 'a\\nb'; do
  project="$(make_project "DB_APP_PWD=placeholder")"
  enc="$(in_lib "${project}" "encode_pwd '${value}'")"
  printf 'DB_APP_PWD="!%s"\n' "${enc}" > "${project}/apply.env"
  out="$(unset DB_APP_PWD; in_lib "${project}" 'source_apply_env; validate_passes; printf "app=[%s]" "${DB_APP_PWD}"')"
  assert_contains "encode_pwd round-trips '${value}'" "app=[${value}]" "${out}"
done

#########################################
# values written by older versions
#########################################

# Older versions wrote `echo <pwd> | base64` unchanged: one line from BSD base64
# and short passwords, wrapped after 76 characters (a quoted multi-line value)
# from setup.sh with GNU base64.
unwrapped="$(echo "${LONG_PWD}" | "${REAL_BASE64}" | tr -d '\n')"
wrapped="$(echo "${LONG_PWD}" | "${REAL_BASE64}" | tr -d '\n' | fold -w 76)"
project="$(make_project "DB_APP_PWD=\"!${unwrapped}\"
DBFLOW_X_PWD=\"!$(echo file_x | "${REAL_BASE64}")\"")"
before="$(cat "${project}/apply.env")"
out="$(unset DB_APP_PWD DBFLOW_X_PWD; in_lib "${project}" \
  'source_apply_env; validate_passes; echo "app=[${DB_APP_PWD}] x=[${DBFLOW_X_PWD}]"')"
assert_contains "older values decode: unwrapped, short" \
  "app=[${LONG_PWD}] x=[file_x]" "${out}"
assert_eq "decoding older values leaves apply.env unchanged" "${before}" "$(cat "${project}/apply.env")"

# a value spanning several lines is no assignment on one line (docs/adr/0008)
project="$(make_project "DB_APP_PWD=\"!${unwrapped}\"
DB_ADMIN_PWD=\"!${wrapped}\"")"
out="$(unset DB_APP_PWD DB_ADMIN_PWD; in_lib "${project}" 'source_apply_env; echo "went on"')"
assert_contains "an older password wrapped after 76 characters stops the script, naming its first line" \
  "./apply.env:2: DB_ADMIN_PWD" "${out}"
if [[ "${out}" != *"${wrapped%%$'\n'*}"* ]]; then pass "and does not show the password"; else fail "and does not show the password"; fi
assert_not_contains "an older password wrapped after 76 characters: nothing runs after the error" "went on" "${out}"

#########################################
# setup.sh -g -w writes the passwords as one base64 line
#########################################

project="$(mktemp -d "${WORK}/project.XXXXXX")"
ln -s "${DBFLOW_DIR}" "${project}/.dbFlow"
(cd "${project}" && env -i PATH="${GNU_LIKE}:${PATH}" HOME="${HOME}" TERM=dumb \
  wiz_project_mode=S wiz_db_app_user=foo wiz_db_app_pwd="${LONG_PWD}" wiz_db_admin_pwd="${LONG_PWD}" \
  wiz_build_branch=develop wiz_create_changelogs=N wiz_depot_path=_depot wiz_stage=develop \
  wiz_sqlcli=sqlplus wiz_logpath=_log wiz_clear_schema_on_init=NO \
  wiz_conn_mode=SQLNET wiz_db_tns=localhost:1521/freepdb1 wiz_db_admin_user=sys \
  bash .dbFlow/setup.sh -g foo -w >/dev/null 2>&1 </dev/null)
assert_eq "setup.sh -g -w with GNU-like base64: each password is one line in apply.env" \
  "DB_APP_PWD=\"!${unwrapped}\"|DB_ADMIN_PWD=\"!${unwrapped}\"" \
  "$(grep -E '^DB_(APP|ADMIN)_PWD=' "${project}/apply.env" | paste -sd '|' -)"

#########################################
# locale: byte-order collation, the user's LANG is kept
#########################################

project="$(make_project 'DB_TNS=file_tns')"
show_locale='echo "lang=[${LANG}] collate=[${LC_COLLATE}] all=[${LC_ALL:-}]"'

out="$(unset LANG LC_ALL LC_COLLATE; in_lib "${project}" "${show_locale}")"
assert_contains "without LANG: LANG defaults to C.UTF-8, LC_COLLATE is C" "lang=[C.UTF-8] collate=[C] all=[]" "${out}"

out="$(unset LC_ALL; LANG=en_US.UTF-8 LC_COLLATE=de_DE.UTF-8 in_lib "${project}" "${show_locale}")"
assert_contains "a LANG set by the user is kept, a user LC_COLLATE is replaced by C" "lang=[en_US.UTF-8] collate=[C] all=[]" "${out}"

# LC_ALL would override LC_COLLATE: it is unset, a set LANG wins over it
out="$(LANG=de_DE.UTF-8 LC_ALL=en_US.UTF-8 in_lib "${project}" "${show_locale}")"
assert_contains "with LANG and LC_ALL set: LANG is kept, LC_ALL is unset" "lang=[de_DE.UTF-8] collate=[C] all=[]" "${out}"

out="$(unset LANG; LC_ALL=en_US.UTF-8 in_lib "${project}" "${show_locale}")"
assert_contains "without LANG: a user LC_ALL becomes LANG and is unset" "lang=[en_US.UTF-8] collate=[C] all=[]" "${out}"

out="$(LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8 in_lib "${project}" "printf 'b\nB\na\nA\n_\n' | sort | paste -sd ' ' -")"
assert_contains "sort uses byte order whatever the user's locale" "A B _ a b" "${out}"

# schema and REST folders use sort -f: case is folded to uppercase, so _ comes after all letters
out="$(LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8 in_lib "${project}" "printf 'b\nB\na\nA\n_\n' | sort -f | paste -sd ' ' -")"
assert_contains "sort -f ignores case and puts _ after letters whatever the user's locale" "A a B b _" "${out}"

#########################################
echo
echo "${passes} passed, ${failures} failed"
[[ ${failures} -eq 0 ]]
