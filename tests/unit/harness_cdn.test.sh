#!/usr/bin/env bash
# Unit tests for the cdn proxy of the Docker test harness (#67): the nginx in
# front of ORDS (tests/nginx/nginx.conf), its compose service under the
# profile cdn and its image, pinned in tests/nginx/nginx.env (not in
# tests/versions.env, which belongs to the test images, ADR 0006).
# No database and no Docker needed; that nginx really drops the underscore
# header is what the canary step of the token-only case checks.
#
#   bash tests/unit/harness_cdn.test.sh

DBFLOW_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
CONF="${DBFLOW_DIR}/tests/nginx/nginx.conf"
COMPOSE="${DBFLOW_DIR}/tests/compose.yml"
VERSIONS="${DBFLOW_DIR}/tests/versions.env"
NGINX_ENV="${DBFLOW_DIR}/tests/nginx/nginx.env"
RUN="${DBFLOW_DIR}/tests/run.sh"

failures=0
passes=0

pass() { passes=$((passes + 1)); echo "ok   - $1"; }
fail() { failures=$((failures + 1)); echo "FAIL - $1"; if [[ -n "${2:-}" ]]; then echo "       $2"; fi; }

assert_eq() {
  local name=$1 expected=$2 actual=$3
  if [[ "${expected}" == "${actual}" ]]; then pass "${name}"; else fail "${name}" "expected '${expected}', got '${actual}'"; fi
}

# directives <file> : the nginx directives, comments and indentation dropped
directives() {
  sed -e 's/#.*//' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' "$1" 2> /dev/null | grep -v '^$'
}

# the nginx service block of compose.yml: from "  nginx:" to the next service or the end
nginx_service() {
  awk '/^  nginx:/ { on = 1; print; next } on && /^  [a-z]/ { on = 0 } on { print }' "${COMPOSE}"
}

#########################################
# tests/nginx/nginx.conf
#########################################

assert_eq "tests/nginx/nginx.conf exists" "YES" "$([[ -f "${CONF}" ]] && echo YES || echo NO)"
assert_eq "it drops headers with an underscore, set explicitly" "1" \
  "$(directives "${CONF}" | grep -c '^underscores_in_headers off;$')"
assert_eq "it ignores invalid headers, set explicitly" "1" \
  "$(directives "${CONF}" | grep -c '^ignore_invalid_headers on;$')"
assert_eq "it passes plain http to the ORDS of the compose project" "1" \
  "$(directives "${CONF}" | grep -c '^proxy_pass http://ords:8080;$')"
assert_eq "it listens on plain http port 80" "1" "$(directives "${CONF}" | grep -c '^listen 80;$')"
assert_eq "no TLS, no buffer or size tuning" "" \
  "$(directives "${CONF}" | grep -E '^(ssl|listen .*ssl|proxy_buffer|client_max_body_size|client_body_buffer_size|large_client_header_buffers|proxy_request_buffering|proxy_http_version)')"

#########################################
# compose.yml, tests/nginx/nginx.env and run.sh
#########################################

service="$(nginx_service)"
assert_eq "compose.yml has an nginx service" "YES" "$([[ -n "${service}" ]] && echo YES || echo NO)"
assert_eq "under the profile cdn" "1" "$(grep -cE '^    profiles: \[ ?"?cdn"? ?\]$' <<< "${service}")"
assert_eq "its image pinned by NGINX_TAG, with no default" "1" \
  "$(grep -cE '^    image: nginx:\$\{NGINX_TAG:\?[^}]*\}$' <<< "${service}")"
assert_eq "with tests/nginx/nginx.conf as its config, read-only" "1" \
  "$(grep -cE '^      - \./nginx/nginx\.conf:/etc/nginx/nginx\.conf:ro$' <<< "${service}")"
assert_eq "it starts after ords" "1" "$(grep -cE '^      - ords$' <<< "${service}")"
# a change of versions.env starts test-images.yml, which republishes the
# images: the nginx of the harness is no part of them
assert_eq "tests/nginx/nginx.env pins an exact nginx release" "1" \
  "$(grep -cE '^NGINX_TAG=[0-9]+\.[0-9]+\.[0-9]+(-[a-z0-9]+)?$' "${NGINX_ENV}" 2> /dev/null)"
assert_eq "run.sh hands it to compose" "1" \
  "$(grep -c '^  NGINX_TAG="$(case_value "${TESTS_DIR}/nginx/nginx.env" NGINX_TAG)"' "${RUN}")"
assert_eq "versions.env does not pin nginx" "" "$(grep -n 'NGINX' "${VERSIONS}")"

#########################################

echo
echo "${passes} passed, ${failures} failed"
[[ ${failures} -eq 0 ]]
