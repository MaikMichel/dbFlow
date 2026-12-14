#!/usr/bin/env bash
# Builds the paired test images (docs/adr/0006-prebuilt-paired-test-images.md)
# from tests/versions.env. Every ARG a Dockerfile declares is passed from the
# key of the same name in versions.env, so no version lives anywhere else.
#
#   tests/images/build.sh [all|db|ords|runner ...]
#
# Environment:
#   IMAGE_PREFIX  name prefix, default "dbflow-test-" (CI: ghcr.io/<owner>/dbflow-test-)
#   TAG_SUFFIX    appended to TEST_IMAGES_TAG, e.g. "-amd64" for a per-arch push
#   PUSH=1        push each image after building it
#   DRY_RUN=1     only print the docker commands

set -o errexit -o nounset -o pipefail

IMAGES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "${IMAGES_DIR}/../.." && pwd)"
VERSIONS="${REPO_DIR}/tests/versions.env"

IMAGE_PREFIX="${IMAGE_PREFIX:-dbflow-test-}"
TAG_SUFFIX="${TAG_SUFFIX:-}"
PUSH="${PUSH:-}"
DRY_RUN="${DRY_RUN:-}"

pinned() {
  local value
  value="$(sed -n "s/^$1=//p" "${VERSIONS}" | head -n 1)"
  if [[ -z "${value}" ]]; then
    echo "build.sh: $1 is not set in tests/versions.env" >&2
    return 1
  fi
  echo "${value}"
}

run() {
  echo "$*"
  [[ -n "${DRY_RUN}" ]] || "$@"
}

image_ref() {
  echo "${IMAGE_PREFIX}$1:$(pinned TEST_IMAGES_TAG)${TAG_SUFFIX}"
}

build_image() {
  local image=$1
  local dockerfile="tests/images/${image}/Dockerfile"
  local -a cmd=(docker build --file "${dockerfile}" --tag "$(image_ref "${image}")")
  local arg

  for arg in $(sed -n 's/^ARG \([A-Z_]*\)$/\1/p' "${REPO_DIR}/${dockerfile}" | sort -u); do
    case "${arg}" in TARGETARCH|TARGETPLATFORM|TARGETOS|BUILDPLATFORM) continue ;; esac
    cmd+=(--build-arg "${arg}=$(pinned "${arg}")")
  done
  cmd+=("tests/images")

  (cd "${REPO_DIR}" && run "${cmd[@]}")
  if [[ -n "${PUSH}" ]]; then
    run docker push "$(image_ref "${image}")"
  fi
}

targets=("$@")
if [[ ${#targets[@]} -eq 0 || "${targets[0]}" == "all" ]]; then
  targets=(runner ords db)
fi

for image in "${targets[@]}"; do
  case "${image}" in
    db|ords|runner) build_image "${image}" ;;
    *) echo "build.sh: unknown image '${image}' (db, ords, runner or all)" >&2; exit 1 ;;
  esac
done
