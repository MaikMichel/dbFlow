#!/usr/bin/env bash
# Helpers shared by the Docker test harness (#70): tests/run.sh on the host
# (bash 3.2 too), tests/lib/case.sh in the runner and the unit tests.

# the public test images of this repository (docs/adr/0006); a fork pulls
# these too, as it publishes none of its own (tests/run.sh, tests/ci/images.sh)
DEFAULT_IMAGE_PREFIX="ghcr.io/maikmichel/dbflow-test-"

# case_value <case-file> <key> : the value of KEY in a test case's file
# (plain KEY=value lines, as in versions.env)
case_value() {
  sed -n "s/^$2=//p" "$1" | head -n 1
}

log() { echo "### $(date +%H:%M:%S) $*"; }

# file_mode <file> : the permission bits of a file, e.g. 600. GNU stat
# (Linux) first: its -f means file system and would print that to stdout;
# BSD stat (macOS) rejects -c without printing anything.
file_mode() {
  stat -c '%a' "$1" 2>/dev/null || stat -f '%Lp' "$1"
}
