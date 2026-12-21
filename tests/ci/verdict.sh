#!/usr/bin/env bash
# The verdict of the aggregate check `harness` of .github/workflows/harness.yml
# (#72), the only check to be required on master:
#
#   tests/ci/verdict.sh <setup-result> <run> <cases-result>
#
#   setup-result  needs.setup.result (success, failure, cancelled, skipped)
#   run           needs.setup.outputs.run: true when the cases were to run,
#                 false for a nightly with nothing new on develop
#   cases-result  needs.cases.result, the result of the whole matrix: success
#                 only when every case job succeeded
#
# Exits 0 (green) when every case passed, or when setup decided not to run and
# no case ran. Anything else is red (exit 1): a failed, cancelled or
# unexpectedly skipped job. A case whose steps were all skipped already fails
# its job (tests/run.sh exits 77). bash 3.2 compatible.

main() {
  local setup=$1 run=$2 cases=$3
  if [[ "${setup}" != "success" ]]; then
    echo "harness: red, setup ${setup:-did not report}"
    return 1
  fi
  case "${run}" in
    true)
      if [[ "${cases}" == "success" ]]; then
        echo "harness: green, every case passed"
        return 0
      fi
      echo "harness: red, the cases ended ${cases:-without a result} (see the failed case jobs)"
      return 1
      ;;
    false)
      if [[ "${cases}" == "skipped" ]]; then
        echo "harness: green, nothing new on develop since the last green nightly, no case ran"
        return 0
      fi
      echo "harness: red, setup decided to skip, but the cases ended ${cases:-without a result}"
      return 1
      ;;
  esac
  echo "harness: red, setup gave no run decision ('${run}')"
  return 1
}

main "$@"
