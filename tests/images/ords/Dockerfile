# ORDS for the dbFlow tests, already configured against the test DB image
# (docs/adr/0006-prebuilt-paired-test-images.md): same ORDS release as the
# DB's ORDS schema, APEX static files served from /i/.
# Build with tests/images/build.sh; every ARG comes from tests/versions.env.
#
# The DB is expected at db:1521/FREEPDB1 (the service name in tests/compose.yml).

ARG ORDS_VERSION
ARG RUNNER_BASE_TAG

# APEX static files (images) of the release installed in the DB image
FROM debian:${RUNNER_BASE_TAG} AS apex-images
ARG APEX_VERSION
SHELL ["/bin/bash", "-o", "pipefail", "-c"]
# hadolint ignore=DL3008
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates curl unzip \
 && curl -fsSL --retry 5 --retry-all-errors -o /tmp/apex.zip "https://download.oracle.com/otn_software/apex/apex_${APEX_VERSION}.zip" \
 && unzip -q /tmp/apex.zip 'apex/images/*' -d /opt \
 && rm -f /tmp/apex.zip

FROM container-registry.oracle.com/database/ords:${ORDS_VERSION}

ARG ORDS_PUBLIC_USER_PWD

LABEL org.opencontainers.image.title="dbFlow test ORDS" \
      org.opencontainers.image.source="https://github.com/MaikMichel/dbFlow" \
      org.opencontainers.image.description="ORDS configured against the dbFlow test DB image, serving APEX. Fixed, non-secret test passwords. Oracle Free Use Terms, see /licenses/." \
      org.opencontainers.image.licenses="LicenseRef-Oracle-Free-Use-Terms" \
      dbflow.license.url="https://www.oracle.com/downloads/licenses/oracle-free-license.html"

SHELL ["/bin/bash", "-o", "pipefail", "-c"]
USER root
COPY licenses/ /licenses/
COPY --from=apex-images /opt/apex/images/ /opt/oracle/apex/images/

ENV ORDS_CONFIG=/etc/ords/config

RUN mkdir -p "${ORDS_CONFIG}" \
 && ords="/opt/oracle/ords/bin/ords --config ${ORDS_CONFIG}" \
 && ${ords} config set db.hostname db \
 && ${ords} config set db.port 1521 \
 && ${ords} config set db.servicename FREEPDB1 \
 && ${ords} config set db.username ORDS_PUBLIC_USER \
 && echo "${ORDS_PUBLIC_USER_PWD}" | ${ords} config secret --password-stdin db.password \
 && ${ords} config set plsql.gateway.mode proxied \
 && ${ords} config set feature.sdw true \
 && ${ords} config set restEnabledSql.active true \
 && ${ords} config set database.api.enabled true \
 && ${ords} config set standalone.static.context.path /i \
 && ${ords} config set standalone.static.path /opt/oracle/apex/images \
 && chown -R oracle "${ORDS_CONFIG}" /licenses /opt/oracle/apex

USER oracle
EXPOSE 8080
ENTRYPOINT ["/opt/oracle/ords/bin/ords", "--config", "/etc/ords/config"]
CMD ["serve", "--port", "8080"]
