#!/usr/bin/env bash
# The pinned test images of a run of .github/workflows/harness.yml (#72):
#
#   tests/ci/images.sh wait   waits until every test image is published at
#                             TEST_IMAGES_TAG (tests/versions.env)
#   tests/ci/images.sh pull   pulls them, and nginx at NGINX_TAG
#                             (tests/nginx/nginx.env)
#
# Why wait: a push to develop that bumps TEST_IMAGES_TAG starts harness.yml
# and test-images.yml at the same time, and the new tag only exists once
# test-images.yml has built and published it (docs/adr/0006). `wait` asks the
# registry (docker manifest inspect, no login needed for the public images)
# every IMAGES_POLL_SECONDS (default 60), at most IMAGES_POLL_TRIES times
# (default 150, so 2.5 hours, above test-images.yml's build timeout), and
# fails with a workflow error naming the tag when it is still missing.
#
# The images are IMAGE_PREFIX<image>:<tag>, IMAGE_PREFIX defaulting to the
# upstream images as for tests/run.sh, so a fork tests against them too.
# Exits 0, 1 (not published in time, a pull failed) or 2 (usage).
# bash 3.2 compatible.

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# shellcheck source=../lib/common.sh
source "${TESTS_DIR}/lib/common.sh"

PREFIX=${IMAGE_PREFIX:-${DEFAULT_IMAGE_PREFIX}}

# refs : the pinned test images, one per line
refs() {
  local tag image
  tag="$(bash "${TESTS_DIR}/images/build.sh" --tag)" || return 1
  for image in $(bash "${TESTS_DIR}/images/build.sh" --images); do
    echo "${PREFIX}${image}:${tag}"
  done
}

# missing <ref>... : prints the refs not (yet) in the registry
missing() {
  local ref
  for ref in "$@"; do
    docker manifest inspect "${ref}" > /dev/null 2>&1 || echo "${ref}"
  done
}

wait_published() {
  local all left names try tries=${IMAGES_POLL_TRIES:-150} poll=${IMAGES_POLL_SECONDS:-60}
  all="$(refs)" || return 1
  try=1
  while :; do
    # shellcheck disable=SC2086 # a list of image refs
    left="$(missing ${all})"
    if [[ -z "${left}" ]]; then
      echo "images.sh: the test images are published"
      return 0
    fi
    names="$(tr '\n' ' ' <<< "${left}")"
    if [[ ${try} -ge ${tries} ]]; then
      echo "::error::The test images are still not published after ${tries} tries: ${names}. Did test-images.yml fail to publish TEST_IMAGES_TAG of tests/versions.env?"
      return 1
    fi
    echo "images.sh: not published yet, waiting for test-images.yml (try ${try}/${tries}, every ${poll}s): ${names}"
    try=$(( try + 1 ))
    sleep "${poll}"
  done
}

pull() {
  local ref nginx
  for ref in $(refs); do
    docker pull "${ref}" || return 1
  done
  nginx="$(case_value "${TESTS_DIR}/nginx/nginx.env" NGINX_TAG)"
  docker pull "nginx:${nginx}" || return 1
}

case "${1:-}" in
  wait) wait_published ;;
  pull) pull ;;
  *) echo "usage: $0 wait | pull" >&2; exit 2 ;;
esac
