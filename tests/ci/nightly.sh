#!/usr/bin/env bash
# Whether the nightly full matrix of .github/workflows/harness.yml (#72) runs:
# it is skipped when nothing was committed to develop since the last green
# nightly.
#
#   tests/ci/nightly.sh <develop-sha>       prints run=true or run=false
#   tests/ci/nightly.sh --marker <sha>      prints the marker's artifact name
#
# A scheduled run always starts on the default branch (master), so its own
# head SHA is not the develop commit it tested. A green nightly therefore
# leaves a marker: an artifact named harness-nightly-<develop sha> (the
# aggregate job `harness` uploads it). This script looks through the
# workflow's latest green scheduled runs, newest first, for the first one
# with a marker, and skips when that marker names <develop-sha>. An expired
# marker is still listed, so it still counts. No green nightly with a marker,
# or an error talking to GitHub, means run: a nightly too many is cheaper
# than one missed.
#
# Needs gh with GH_TOKEN (actions: read) and GITHUB_REPOSITORY (owner/repo).
# Exits 0, or 2 on a usage error. bash 3.2 compatible.

WORKFLOW=harness.yml
MARKER_PREFIX=harness-nightly-
LOOKBACK=10

marker() { echo "${MARKER_PREFIX}$1"; }

valid_sha() { [[ "$1" =~ ^[0-9a-f]{40}$ ]]; }

# print_run <true|false> <reason> : prints the step output run=<true|false>,
# and the reason to stderr (the log)
print_run() {
  echo "nightly.sh: $2" >&2
  echo "run=$1"
}

# last_green_sha : the develop SHA of the newest marker of a green nightly;
# returns 1 when GitHub cannot be asked
last_green_sha() {
  local ids id names name
  ids="$(gh api "repos/${GITHUB_REPOSITORY}/actions/workflows/${WORKFLOW}/runs?event=schedule&status=success&per_page=${LOOKBACK}" \
           --jq '.workflow_runs[].id')" || return 1
  for id in ${ids}; do
    names="$(gh api "repos/${GITHUB_REPOSITORY}/actions/runs/${id}/artifacts?per_page=100" \
               --jq '.artifacts[].name')" || return 1
    for name in ${names}; do
      if [[ "${name}" == "${MARKER_PREFIX}"* ]] && valid_sha "${name#"${MARKER_PREFIX}"}"; then
        echo "${name#"${MARKER_PREFIX}"}"
        return 0
      fi
    done
  done
}

main() {
  if [[ "${1:-}" == "--marker" ]]; then
    valid_sha "${2:-}" || { echo "nightly.sh: --marker needs a full commit SHA" >&2; return 2; }
    marker "$2"
    return 0
  fi
  local sha=${1:-} last
  if ! valid_sha "${sha}"; then
    echo "usage: $0 <develop-sha> | --marker <sha>  (a full lowercase commit SHA)" >&2
    return 2
  fi
  if [[ -z "${GITHUB_REPOSITORY:-}" ]]; then
    echo "nightly.sh: GITHUB_REPOSITORY (owner/repo) is not set" >&2
    return 2
  fi

  if ! last="$(last_green_sha)"; then
    echo "::warning::Could not look up the last green nightly, running the nightly anyway" >&2
    print_run true "no answer from GitHub"
  elif [[ -z "${last}" ]]; then
    print_run true "no green nightly with a marker in the last ${LOOKBACK}, running"
  elif [[ "${last}" == "${sha}" ]]; then
    print_run false "develop is still at ${sha}, which the last green nightly tested: nothing new, skipping"
  else
    print_run true "develop moved from ${last} (last green nightly) to ${sha}, running"
  fi
  return 0
}

main "$@"
