#!/usr/bin/env bash
# Builds the paired test images (docs/adr/0006-prebuilt-paired-test-images.md)
# from tests/versions.env. Every ARG a Dockerfile declares is passed from the
# key of the same name in versions.env, so no version lives anywhere else.
#
#   tests/images/build.sh [all|db|ords|runner ...]   build images
#   tests/images/build.sh --push [all|db|ords|runner ...]
#                                                    push images built before
#   tests/images/build.sh --tag                      print TEST_IMAGES_TAG
#   tests/images/build.sh --images                   print the image names
#
# Sourcing it only defines IMAGES, pinned and dockerfile_args (used by
# tests/unit/test_images.test.sh); it builds nothing.
#
# Environment:
#   IMAGE_PREFIX  name prefix, default "dbflow-test-" (CI: ghcr.io/<owner>/dbflow-test-)
#   TAG_SUFFIX    appended to TEST_IMAGES_TAG, e.g. "-amd64" for a per-arch push
#   DRY_RUN=1     only print the docker commands

IMAGES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "${IMAGES_DIR}/../.." && pwd)"
VERSIONS="${REPO_DIR}/tests/versions.env"

# the paired set, in build order
IMAGES=(runner ords db)

# value of KEY in versions.env (plain KEY=value lines, no quoting)
pinned() {
  local value
  value="$(sed -n "s/^$1=//p" "${VERSIONS}" | head -n 1)"
  if [[ -z "${value}" ]]; then
    echo "build.sh: $1 is not set in tests/versions.env" >&2
    return 1
  fi
  echo "${value}"
}

# build args a Dockerfile declares, without Docker's builtin platform ARGs
dockerfile_args() {
  sed -n 's/^ARG \([A-Z_]*\).*/\1/p' "$1" \
    | grep -Ev '^(TARGETARCH|TARGETPLATFORM|TARGETOS|TARGETVARIANT|BUILDPLATFORM|BUILDOS|BUILDARCH)$' \
    | sort -u
}

run() {
  echo "$*"
  [[ -n "${DRY_RUN:-}" ]] || "$@"
}

image_ref() {
  echo "${IMAGE_PREFIX:-dbflow-test-}$1:$(pinned TEST_IMAGES_TAG)${TAG_SUFFIX:-}"
}

build_image() {
  local image=$1
  local dockerfile="tests/images/${image}/Dockerfile"
  local -a cmd=(docker build --file "${dockerfile}" --tag "$(image_ref "${image}")")
  local arg

  for arg in $(dockerfile_args "${REPO_DIR}/${dockerfile}"); do
    cmd+=(--build-arg "${arg}=$(pinned "${arg}")")
  done
  cmd+=("tests/images")

  (cd "${REPO_DIR}" && run "${cmd[@]}")
}

push_image() {
  run docker push "$(image_ref "$1")"
}

main() {
  local action=build_image
  local image

  case "${1:-all}" in
    --tag)    pinned TEST_IMAGES_TAG; return ;;
    --images) printf '%s\n' "${IMAGES[@]}"; return ;;
    --push)   action=push_image; shift ;;
  esac
  local -a targets=("${@:-all}")
  [[ "${targets[0]}" == all ]] && targets=("${IMAGES[@]}")

  for image in "${targets[@]}"; do
    case " ${IMAGES[*]} " in
      *" ${image} "*) "${action}" "${image}" ;;
      *) echo "build.sh: unknown image '${image}' (${IMAGES[*]} or all)" >&2; return 1 ;;
    esac
  done
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  set -o errexit -o nounset -o pipefail
  main "$@"
fi
