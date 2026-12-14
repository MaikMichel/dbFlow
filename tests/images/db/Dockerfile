# Oracle Database 23ai Free with APEX, the ORDS schema and utPLSQL installed at
# build time (docs/adr/0006-prebuilt-paired-test-images.md).
# Build with tests/images/build.sh; every ARG comes from tests/versions.env.
#
# The base is the full database/free image: lite has no XML DB, which APEX needs.

ARG DB_VERSION
ARG ORDS_VERSION

# Only borrowed at build time to install the ORDS schema with the very ORDS
# release the ORDS image runs.
FROM container-registry.oracle.com/database/ords:${ORDS_VERSION} AS ords

FROM container-registry.oracle.com/database/free:${DB_VERSION}

ARG APEX_VERSION
ARG UTPLSQL_VERSION
ARG DB_SYS_PWD
ARG ORDS_PUBLIC_USER_PWD
ARG APEX_ADMIN_PWD

LABEL org.opencontainers.image.title="dbFlow test DB" \
      org.opencontainers.image.source="https://github.com/MaikMichel/dbFlow" \
      org.opencontainers.image.description="Oracle Database Free with APEX, the ORDS schema and utPLSQL for the dbFlow tests. Fixed, non-secret test passwords. Oracle Free Use Terms, see /licenses/." \
      org.opencontainers.image.licenses="LicenseRef-Oracle-Free-Use-Terms" \
      dbflow.license.url="https://www.oracle.com/downloads/licenses/oracle-free-license.html"

# Fixed test password (tests/versions.env), not a secret. The base image's
# startup keeps SYS/SYSTEM/PDBADMIN on this value.
ENV ORACLE_PWD=${DB_SYS_PWD}

USER root
COPY licenses/ /licenses/
RUN chown -R oracle:oinstall /licenses
USER oracle

COPY --chown=oracle:oinstall db/install.sh /tmp/dbflow-install.sh

RUN --mount=type=bind,from=ords,source=/opt,target=/mnt/ords-opt \
    APEX_VERSION="${APEX_VERSION}" \
    UTPLSQL_VERSION="${UTPLSQL_VERSION}" \
    ORDS_PUBLIC_USER_PWD="${ORDS_PUBLIC_USER_PWD}" \
    APEX_ADMIN_PWD="${APEX_ADMIN_PWD}" \
    ORDS_HOME=/mnt/ords-opt/oracle/ords \
    ORDS_JAVA=/mnt/ords-opt/graalvm/bin/java \
    bash /tmp/dbflow-install.sh \
 && rm -f /tmp/dbflow-install.sh

# CMD and HEALTHCHECK come from the base image: runOracle.sh starts the
# prebuilt database, checkDBStatus.sh reports when it is open.
