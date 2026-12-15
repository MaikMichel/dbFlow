#!/usr/bin/env bash
# Unit tests for CI mode (issue #52, GLOSSARY.md "CI mode"):
# a run is in CI mode when DBFLOW_JENKINS is set or stdin is not a terminal.
# In CI mode no script waits for input.
# No database needed. Tests that need a terminal run under script(1).
#
#   bash tests/unit/ci_mode.test.sh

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

# Runs a snippet in a fresh bash that has sourced lib.sh in an empty project dir.
# stdin is whatever the caller gives it.
in_lib() {
  local project="${WORK}/lib_project"
  mkdir -p "${project}"
  (cd "${project}" && bash -c "source '${DBFLOW_DIR}/lib.sh'; set +o errexit; $1" 2>&1)
}

# Same, but errexit stays on, as lib.sh sets it for every dbFlow script.
in_lib_strict() {
  local project="${WORK}/lib_project"
  mkdir -p "${project}"
  (cd "${project}" && bash -c "source '${DBFLOW_DIR}/lib.sh'; $1" 2>&1)
}

# Same, but with stdin on a terminal (script(1) allocates a pty).
# $2 is fed to the terminal as keyboard input.
in_lib_tty() {
  local project="${WORK}/lib_project"
  mkdir -p "${project}"
  local snippet_file
  snippet_file="$(mktemp "${WORK}/snippet.XXXXXX")"
  printf '%s\n' "cd '${project}' && source '${DBFLOW_DIR}/lib.sh'; set +o errexit; $1" > "${snippet_file}"
  on_tty "${snippet_file}" "${2:-}"
}

# Runs bash <file> with stdin on a pty, typing $2 into it. Output without CRs.
on_tty() {
  if [[ "$(uname)" == "Darwin" ]]; then
    { printf '%b' "${2:-}"; sleep 1; } | script -q /dev/null bash "$1" 2>&1 | tr -d '\r'
  else
    { printf '%b' "${2:-}"; sleep 1; } | script -qec "bash '$1'" /dev/null 2>&1 | tr -d '\r'
  fi
}

#########################################
# is_ci_mode
#########################################

assert_eq "is_ci_mode is on without a terminal" \
  "CI_ON" \
  "$(in_lib 'unset DBFLOW_JENKINS; is_ci_mode && echo CI_ON || echo CI_OFF' </dev/null)"

assert_contains "is_ci_mode is on when DBFLOW_JENKINS is set, even on a terminal" \
  "CI_ON" \
  "$(in_lib_tty 'DBFLOW_JENKINS=1; is_ci_mode && echo CI_ON || echo CI_OFF')"

assert_contains "is_ci_mode is off on a terminal without DBFLOW_JENKINS" \
  "CI_OFF" \
  "$(in_lib_tty 'unset DBFLOW_JENKINS; is_ci_mode && echo CI_ON || echo CI_OFF')"

#########################################
# ask4pwd
#########################################

out="$(run_bounded 5 in_lib_strict 'ask4pwd "Password: " DB_APP_PWD; echo "AFTER rc=$? pass=${pass}"' </dev/null)"
assert_contains "ask4pwd without a terminal stops a caller running under errexit" "rc=1" "${out}"
assert_not_contains "ask4pwd without a terminal: the errexit caller does not go on" "AFTER" "${out}"
assert_contains "ask4pwd without a terminal names the variable to set" "DB_APP_PWD" "${out}"
assert_not_contains "ask4pwd without a terminal does not call stty" "stty" "${out}"

out="$(run_bounded 5 in_lib 'ask4pwd "Password: " DB_APP_PWD; echo "AFTER rc=$? pass=${pass}"' </dev/null)"
assert_contains "ask4pwd without a terminal returns non-zero instead of exiting the shell" "AFTER rc=1 pass=" "${out}"

out="$(printf 'secret\n' | run_bounded 5 in_lib 'ask4pwd "Password: " DB_ADMIN_PWD; echo "AFTER pass=${pass}"')"
assert_not_contains "ask4pwd never reads a password from piped stdin" "pass=secret" "${out}"
assert_contains "ask4pwd with piped stdin names the variable to set" "DB_ADMIN_PWD" "${out}"

out="$(run_bounded 10 in_lib_tty 'DBFLOW_JENKINS=1; ask4pwd "Password: " DB_APP_PWD; echo "AFTER pass=${pass}"' 'secret\n')"
assert_not_contains "ask4pwd with DBFLOW_JENKINS does not read from the terminal" "pass=secret" "${out}"
assert_contains "ask4pwd with DBFLOW_JENKINS names the variable to set" "DB_APP_PWD" "${out}"

out="$(run_bounded 10 in_lib_tty 'unset DBFLOW_JENKINS; ask4pwd "Password: " DB_APP_PWD; echo "AFTER pass=${pass}"' 'secret\n')"
assert_contains "ask4pwd on a terminal still reads the password" "AFTER pass=secret" "${out}"

#########################################
# ask4admin_user
#########################################

out="$(run_bounded 5 in_lib_strict 'unset DB_ADMIN_USER; ask4admin_user; echo "AFTER user=${DB_ADMIN_USER}"' </dev/null)"
assert_contains "ask4admin_user without a terminal names DB_ADMIN_USER" "DB_ADMIN_USER" "${out}"
assert_contains "ask4admin_user without a terminal stops a caller running under errexit" "rc=1" "${out}"
assert_not_contains "ask4admin_user without a terminal: the errexit caller does not go on" "AFTER" "${out}"

out="$(run_bounded 5 in_lib 'unset DB_ADMIN_USER; ask4admin_user; echo "AFTER rc=$? user=${DB_ADMIN_USER}"' </dev/null)"
assert_contains "ask4admin_user without a terminal returns non-zero instead of exiting the shell" "AFTER rc=1 user=" "${out}"
assert_not_contains "ask4admin_user without a terminal does not fall back to sys" "user=sys" "${out}"

out="$(run_bounded 5 in_lib 'DB_ADMIN_USER=admin; ask4admin_user; echo "AFTER user=${DB_ADMIN_USER}"' </dev/null)"
assert_contains "ask4admin_user keeps a given DB_ADMIN_USER in CI mode" "AFTER user=admin" "${out}"

out="$(run_bounded 10 in_lib_tty 'unset DBFLOW_JENKINS DB_ADMIN_USER; ask4admin_user; echo "AFTER user=${DB_ADMIN_USER}"' '\n')"
assert_contains "ask4admin_user on a terminal defaults to sys" "AFTER user=sys" "${out}"

out="$(run_bounded 10 in_lib_tty 'unset DBFLOW_JENKINS DB_ADMIN_USER; ask4admin_user; echo "AFTER user=${DB_ADMIN_USER}"' 'admin\n')"
assert_contains "ask4admin_user on a terminal takes the answer" "AFTER user=admin" "${out}"

#########################################
# check_remind_me
#########################################

out="$(run_bounded 5 in_lib 'REMIND_ME="drop the old view first"; check_remind_me; echo "AFTER rc=$?"' </dev/null)"
assert_contains "REMIND_ME in CI mode continues" "AFTER rc=0" "${out}"
assert_contains "REMIND_ME in CI mode prints the reminder" "drop the old view first" "${out}"

out="$(run_bounded 10 in_lib_tty 'unset DBFLOW_JENKINS; REMIND_ME="drop the old view first"; check_remind_me; echo "AFTER rc=$?"' 'n')"
assert_not_contains "REMIND_ME on a terminal still stops when answered n" "AFTER rc=0" "${out}"

out="$(run_bounded 10 in_lib_tty 'unset DBFLOW_JENKINS; REMIND_ME="drop the old view first"; check_remind_me; echo "AFTER rc=$?"' 'y')"
assert_contains "REMIND_ME on a terminal still continues when answered y" "AFTER rc=0" "${out}"

#########################################
# apply.sh --stepwise
#########################################

# An empty project: .dbFlow points to this checkout, nothing else exists, so
# check_vars (right after argument parsing) fails with "Depotpath not defined".
APPLY_PROJECT="${WORK}/apply_project"
mkdir -p "${APPLY_PROJECT}"
ln -s "${DBFLOW_DIR}" "${APPLY_PROJECT}/.dbFlow"

run_apply() { (cd "${APPLY_PROJECT}" && .dbFlow/apply.sh "$@"); }

out="$(run_bounded 10 run_apply --patch --version 1.0.0 --stepwise </dev/null)"
assert_not_contains "apply.sh -s in CI mode exits non-zero" "rc=0" "${out}"
assert_contains "apply.sh -s in CI mode says why it stops" "stepwise" "${out}"
assert_not_contains "apply.sh -s in CI mode stops during argument parsing" "Depotpath not defined" "${out}"

out="$(run_bounded 10 run_apply -p -v 1.0.0 -s </dev/null)"
assert_contains "apply.sh with short -s in CI mode says why it stops" "stepwise" "${out}"

out="$(run_bounded 10 run_apply --patch --version 1.0.0 </dev/null)"
assert_not_contains "apply.sh without -s in CI mode gets past argument parsing" "stepwise" "${out}"

APPLY_SNIPPET="${WORK}/apply_tty.sh"
printf '%s\n' "unset DBFLOW_JENKINS; cd '${APPLY_PROJECT}' && .dbFlow/apply.sh --patch --version 1.0.0 --stepwise" > "${APPLY_SNIPPET}"
out="$(run_bounded 10 on_tty "${APPLY_SNIPPET}")"
assert_contains "apply.sh -s on a terminal gets past argument parsing" "Depotpath not defined" "${out}"

#########################################
# apply.sh --init confirmation
#########################################

out="$(run_bounded 10 env -u DBFLOW_JENKINS bash -c "cd '${APPLY_PROJECT}' && .dbFlow/apply.sh --init --version 1.0.0" </dev/null)"
assert_not_contains "apply.sh --init without a terminal does not ask" "Do you want to proceed" "${out}"
assert_contains "apply.sh --init without a terminal goes on like DBFLOW_JENKINS" "Depotpath not defined" "${out}"

printf '%s\n' "unset DBFLOW_JENKINS; cd '${APPLY_PROJECT}' && .dbFlow/apply.sh --init --version 1.0.0" > "${APPLY_SNIPPET}"
out="$(run_bounded 10 on_tty "${APPLY_SNIPPET}" 'n')"
assert_contains "apply.sh --init on a terminal still asks" "Do you want to proceed" "${out}"
assert_contains "apply.sh --init on a terminal explains CI mode" "CI mode (DBFLOW_JENKINS set or no terminal)" "${out}"
assert_not_contains "apply.sh --init on a terminal drops the old CI/CD wording" "CI/CD not set" "${out}"
assert_not_contains "apply.sh --init on a terminal stops when answered n" "Depotpath not defined" "${out}"

#########################################
# setup.sh --install
#########################################

# A generated project only needs db/_setup for --install to get as far as
# the questions. Nothing connects: the run must stop before check_admin_connection.
SETUP_PROJECT="${WORK}/setup_project"
mkdir -p "${SETUP_PROJECT}/db/_setup"
ln -s "${DBFLOW_DIR}" "${SETUP_PROJECT}/.dbFlow"

run_setup() { (cd "${SETUP_PROJECT}" && env "$@" .dbFlow/setup.sh --install); }

out="$(run_bounded 10 run_setup -u DB_ADMIN_USER -u DB_ADMIN_PWD DB_TNS=db:1521/pdb </dev/null)"
assert_not_contains "setup.sh --install without DB_ADMIN_USER in CI mode exits non-zero" "rc=0" "${out}"
assert_contains "setup.sh --install without DB_ADMIN_USER in CI mode names the variable" "DB_ADMIN_USER" "${out}"
assert_not_contains "setup.sh --install in CI mode does not fall back to sys" "user sys" "${out}"

out="$(run_bounded 10 run_setup -u DB_ADMIN_PWD DB_ADMIN_USER=sys DB_TNS=db:1521/pdb </dev/null)"
assert_not_contains "setup.sh --install without DB_ADMIN_PWD in CI mode exits non-zero" "rc=0" "${out}"
assert_contains "setup.sh --install without DB_ADMIN_PWD in CI mode names the variable" "DB_ADMIN_PWD" "${out}"
assert_not_contains "setup.sh --install in CI mode never calls stty" "stty" "${out}"

out="$(run_bounded 10 run_setup -u DB_APP_PWD DB_ADMIN_USER=sys DB_ADMIN_PWD=x DB_APP_USER=app DB_TNS=db:1521/pdb </dev/null)"
assert_contains "setup.sh --install without DB_APP_PWD in CI mode names the variable" "DB_APP_PWD" "${out}"
assert_not_contains "setup.sh --install without DB_APP_PWD in CI mode exits non-zero" "rc=0" "${out}"

#########################################
# setup.sh --generate: the wizard's password questions
#########################################

# The wizard's password questions are optional ("leave blank and you will be
# asked for"). In CI mode they take that default instead of stopping the run.
WIZARD_PROJECT="${WORK}/wizard_project"
mkdir -p "${WIZARD_PROJECT}"
ln -s "${DBFLOW_DIR}" "${WIZARD_PROJECT}/.dbFlow"
run_wizard() { (cd "${WIZARD_PROJECT}" && printf '\n%.0s' {1..40} | env -u DBFLOW_JENKINS -u DB_ADMIN_PWD -u DB_APP_PWD .dbFlow/setup.sh --generate demo); }

out="$(run_bounded 20 run_wizard)"
assert_not_contains "setup.sh wizard in CI mode does not stop at the optional password questions" "no one can enter a password" "${out}"
assert_not_contains "setup.sh wizard in CI mode never calls stty" "stty" "${out}"
assert_contains "setup.sh wizard in CI mode writes apply.env" "yes" "$([[ -f "${WIZARD_PROJECT}/apply.env" ]] && echo yes)"
assert_not_contains "setup.sh wizard in CI mode leaves the passwords blank" "PWD=x" "$(grep -E '^DB_(ADMIN|APP)_PWD=.' "${WIZARD_PROJECT}/apply.env" 2>/dev/null | sed 's/=.*/=x/')"

#########################################
# build.sh: pushing the artifact to a git depot
#########################################

# A project generated by the wizard, committed on branch develop (so build.sh
# does not offer to tag a version). Its depot is a git repo with an origin.
BUILD_PROJECT="${WORK}/build_project"
mkdir -p "${BUILD_PROJECT}"
ln -s "${DBFLOW_DIR}" "${BUILD_PROJECT}/.dbFlow"
(
  cd "${BUILD_PROJECT}" || exit 1
  printf '\n%.0s' {1..40} | env -u DBFLOW_JENKINS .dbFlow/setup.sh --generate demo
  printf '.dbFlow\n_depot\n' >> .gitignore
  git init -q -b develop .
  git config user.email test@example.com; git config user.name test; git config commit.gpgsign false
  git add -A && git commit -q -m init
  git init -q --bare "${WORK}/build_depot.origin.git"
  git init -q -b master _depot
  cd _depot && git config user.email test@example.com && git config user.name test && git config commit.gpgsign false
  git commit -q --allow-empty -m depot && git remote add origin "${WORK}/build_depot.origin.git" && git push -q -u origin master
) >/dev/null 2>&1
depot_commits() { git -C "${BUILD_PROJECT}/_depot" rev-list --count HEAD; }

before="$(depot_commits)"
out="$(run_bounded 60 env DBFLOW_JENKINS=1 bash -c "cd '${BUILD_PROJECT}' && .dbFlow/build.sh --init --version 1.0.0" </dev/null)"
assert_contains "build.sh with DBFLOW_JENKINS builds the artifact" "rc=0" "${out}"
assert_contains "build.sh with DBFLOW_JENKINS says it skips the depot push and why" "DBFLOW_JENKINS is set: the artifact is not pushed to the depot" "${out}"
assert_eq "build.sh with DBFLOW_JENKINS does not commit to the depot" "${before}" "$(depot_commits)"

out="$(run_bounded 60 env -u DBFLOW_JENKINS bash -c "cd '${BUILD_PROJECT}' && .dbFlow/build.sh --init --version 1.0.1" </dev/null)"
assert_contains "build.sh without a terminal builds the artifact" "rc=0" "${out}"
assert_not_contains "build.sh without a terminal and without DBFLOW_JENKINS does not skip the depot push" "not pushed to the depot" "${out}"
assert_not_contains "build.sh without a terminal and without DBFLOW_JENKINS still pushes the artifact to the depot" "${before}" "$(depot_commits)"

#########################################
# setup features: install_{logger,tapi,teplsql,utplsql}.sh
#########################################

# A project with db/_setup/features holding a copy of the feature script.
# Nothing is downloaded and nothing connects: curl and unzip are stubs on
# PATH, SQLCLI is a stub that answers "true" (the feature is installed) and
# logs every script it gets to sqlcli.log.
FEATURE_PROJECT="${WORK}/feature_project"
FEATURE_BIN="${WORK}/feature_bin"
mkdir -p "${FEATURE_PROJECT}/db/_setup/features" "${FEATURE_BIN}"
ln -s "${DBFLOW_DIR}" "${FEATURE_PROJECT}/.dbFlow"
: > "${FEATURE_PROJECT}/build.env"
printf 'SQLCLI=%s\n' "${FEATURE_BIN}/sqlcli" > "${FEATURE_PROJECT}/apply.env"
cat > "${FEATURE_BIN}/sqlcli" <<STUB
#!/usr/bin/env bash
{ echo "sqlcli \$*"; cat; } >> "${FEATURE_PROJECT}/sqlcli.log"
echo true
STUB
cat > "${FEATURE_BIN}/curl" <<'STUB'
#!/usr/bin/env bash
if [[ " $* " == *" -w "* ]]; then echo "https://github.com/x/y/releases/tag/v1.2.3"; exit 0; fi
touch "$(basename "${@: -1}")"
STUB
printf '#!/usr/bin/env bash\nexit 0\n' > "${FEATURE_BIN}/unzip"
chmod +x "${FEATURE_BIN}"/*

# run_feature <feature> [env args...]: runs install_<feature>.sh without
# arguments (no -f). stdin is the caller's.
run_feature() {
  local feature=$1; shift
  local dir="${FEATURE_PROJECT}/db/_setup/features"
  rm -f "${FEATURE_PROJECT}/sqlcli.log"
  cp "${DBFLOW_DIR}/scripts/setup/features/install_${feature}.sh" "${dir}/"
  mkdir -p "${dir}/logger" "${dir}/tapi-v1.2.3/table-api-generator-1.2.3" \
           "${dir}/tePLSQL-v1.2.3/tePLSQL-1.2.3" "${dir}/utplsql/utPLSQL/source"
  (cd "${dir}" && env "$@" PATH="${FEATURE_BIN}:${PATH}" bash "./install_${feature}.sh")
}

for feature in logger tapi teplsql utplsql; do
  out="$(run_bounded 10 run_feature "${feature}" -u DBFLOW_JENKINS DB_ADMIN_USER=sys DB_ADMIN_PWD=x </dev/null)"
  assert_contains "install_${feature}.sh in CI mode keeps an installed feature and goes on" "rc=0" "${out}"
  assert_contains "install_${feature}.sh in CI mode says the feature is already installed and kept" "already installed" "${out}"
  assert_not_contains "install_${feature}.sh in CI mode does not drop the installed feature" "drop user" "$(cat "${FEATURE_PROJECT}/sqlcli.log" 2>/dev/null)"

  out="$(run_bounded 10 run_feature "${feature}" -u DBFLOW_JENKINS -u DB_ADMIN_USER DB_ADMIN_PWD=x </dev/null)"
  assert_not_contains "install_${feature}.sh without DB_ADMIN_USER in CI mode exits non-zero" "rc=0" "${out}"
  assert_contains "install_${feature}.sh without DB_ADMIN_USER in CI mode names the variable" "DB_ADMIN_USER" "${out}"

  FEATURE_SNIPPET="${WORK}/feature_tty.sh"
  printf '%s\n' "unset DBFLOW_JENKINS; $(declare -f run_feature); run_feature ${feature} DB_ADMIN_USER=sys DB_ADMIN_PWD=x" > "${FEATURE_SNIPPET}"
  out="$(FEATURE_PROJECT="${FEATURE_PROJECT}" FEATURE_BIN="${FEATURE_BIN}" DBFLOW_DIR="${DBFLOW_DIR}" run_bounded 10 on_tty "${FEATURE_SNIPPET}" 'n\n')"
  assert_contains "install_${feature}.sh on a terminal still asks before reinstalling" "Would you like to reinstall" "${out}"
done

#########################################
# release.sh: the version tag exists on another commit
#########################################

# A project repo with an origin. Tag 1.0.0 sits on an old master commit,
# master has moved on, develop has a new commit. .dbFlow holds this
# checkout's lib.sh and release.sh and a build.sh stub, so nothing is built.
# Prints the commit 1.0.0 points to locally, at origin, and master's commit.
make_release_repo() {
  local repo=$1
  local origin="${repo}.origin.git"
  rm -rf "${repo}" "${origin}"
  git init -q --bare "${origin}"
  git init -q -b master "${repo}"
  (
    cd "${repo}" || exit 1
    git config user.email test@example.com
    git config user.name test
    git config commit.gpgsign false
    git config tag.gpgsign false
    mkdir .dbFlow
    ln -s "${DBFLOW_DIR}/lib.sh" .dbFlow/lib.sh
    ln -s "${DBFLOW_DIR}/release.sh" .dbFlow/release.sh
    printf '#!/usr/bin/env bash\necho "build stub $*"\n' > .dbFlow/build.sh
    chmod +x .dbFlow/build.sh
    printf '.dbFlow/\nrelease.log\n' > .gitignore
    echo a > a.txt && git add . && git commit -q -m A
    git tag 1.0.0
    git remote add origin "${origin}"
    git push -q -u origin master
    git push -q origin 1.0.0
    git checkout -q -b develop
    echo b > b.txt && git add . && git commit -q -m B
    git push -q -u origin develop
    git checkout -q master
    echo c > c.txt && git add . && git commit -q -m C
    git push -q
  ) >/dev/null 2>&1
}

release_tag_state() {
  local repo=$1
  echo "local=$(git -C "${repo}" rev-parse '1.0.0^{commit}')"
  echo "origin=$(git -C "${repo}.origin.git" rev-parse '1.0.0^{commit}')"
  echo "master=$(git -C "${repo}" rev-parse master)"
}

RELEASE_REPO="${WORK}/release_project"
make_release_repo "${RELEASE_REPO}"
old_tag="$(git -C "${RELEASE_REPO}" rev-parse '1.0.0^{commit}')"

run_release() { (cd "${RELEASE_REPO}" && env -u DBFLOW_JENKINS .dbFlow/release.sh --source develop --target master --version 1.0.0); }

out="$(run_bounded 20 run_release </dev/null)"
assert_contains "release.sh in CI mode goes on when the tag exists on another commit" "rc=0" "${out}"
state="$(release_tag_state "${RELEASE_REPO}")"
master_now="$(git -C "${RELEASE_REPO}" rev-parse master)"
assert_contains "release.sh in CI mode moves the local tag to the target branch" "local=${master_now}" "${state}"
assert_contains "release.sh in CI mode moves the tag at origin" "origin=${master_now}" "${state}"
assert_not_contains "release.sh in CI mode no longer points the tag at the old commit" "local=${old_tag}" "${state}"

make_release_repo "${RELEASE_REPO}"
old_tag="$(git -C "${RELEASE_REPO}" rev-parse '1.0.0^{commit}')"
RELEASE_SNIPPET="${WORK}/release_tty.sh"
printf '%s\n' "unset DBFLOW_JENKINS; cd '${RELEASE_REPO}' && .dbFlow/release.sh --source develop --target master --version 1.0.0" > "${RELEASE_SNIPPET}"
out="$(run_bounded 20 on_tty "${RELEASE_SNIPPET}" 'n')"
assert_contains "release.sh on a terminal still asks before moving the tag" "Press y to recreate tag" "${out}"
assert_contains "release.sh on a terminal keeps the tag when answered n" "local=${old_tag}" "$(release_tag_state "${RELEASE_REPO}")"

#########################################
echo
echo "${passes} passed, ${failures} failed"
[[ ${failures} -eq 0 ]]
