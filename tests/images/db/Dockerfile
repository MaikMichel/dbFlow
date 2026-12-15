# Oracle Database 23ai Free with APEX, the ORDS schema and utPLSQL installed at
# build time (docs/adr/0006-prebuilt-paired-test-images.md).
# Build with tests/images/build.sh; every ARG comes from tests/versions.env.
#
# The base is the full database/free image: lite has no XML DB, which APEX needs.
# The install runs in a throwaway stage; the final image takes only the
# resulting /opt/oracle/oradata (datafiles, spfile, network config), so ORDS
# and the install media never end up in it. The base image declares no VOLUME,
# so RUN writes to oradata persist with the classic builder and BuildKit alike;
# it links $ORACLE_HOME/dbs (spfile, orapw) and network/admin into
# oradata/dbconfig, which install.sh checks. The base ships oradata as
# prebuilt-oradata.tar.gz that startPrebuilt.sh expands on an empty oradata;
# the final image's oradata is not empty, so it starts the installed DB as is
# (the unused tarball stays in the base layer).

ARG DB_VERSION
ARG ORDS_VERSION
ARG TEMURIN_TAG

# Only borrowed to install the ORDS schema with the very ORDS release the ORDS
# image runs.
FROM container-registry.oracle.com/database/ords:${ORDS_VERSION} AS ords
FROM eclipse-temurin:${TEMURIN_TAG} AS java

FROM container-registry.oracle.com/database/free:${DB_VERSION} AS install

ARG APEX_VERSION
ARG ORDS_VERSION
ARG UTPLSQL_VERSION
ARG DB_SYS_PWD
ARG ORDS_PUBLIC_USER_PWD
ARG APEX_ADMIN_PWD

COPY --from=java /opt/java/openjdk/ /tmp/ords-java/
COPY --from=ords /opt/oracle/ords/ /tmp/ords/
COPY db/install.sh /tmp/dbflow-install.sh

RUN APEX_VERSION="${APEX_VERSION}" \
    ORDS_VERSION="${ORDS_VERSION}" \
    UTPLSQL_VERSION="${UTPLSQL_VERSION}" \
    ORACLE_PWD="${DB_SYS_PWD}" \
    ORDS_PUBLIC_USER_PWD="${ORDS_PUBLIC_USER_PWD}" \
    APEX_ADMIN_PWD="${APEX_ADMIN_PWD}" \
    ORDS_HOME=/tmp/ords \
    ORDS_JAVA_HOME=/tmp/ords-java \
    LICENSES_DIR=/home/oracle/licenses \
    bash /tmp/dbflow-install.sh

FROM container-registry.oracle.com/database/free:${DB_VERSION}

ARG DB_SYS_PWD

LABEL org.opencontainers.image.title="dbFlow test DB" \
      org.opencontainers.image.source="https://github.com/MaikMichel/dbFlow" \
      org.opencontainers.image.description="Oracle Database Free with APEX, the ORDS schema and utPLSQL for the dbFlow tests. Fixed, non-secret test passwords. Oracle Free Use Terms, see /licenses/." \
      org.opencontainers.image.licenses="https://www.oracle.com/downloads/licenses/oracle-free-license.html"

# Fixed test password (tests/versions.env), not a secret. The base image's
# startup keeps SYS/SYSTEM/PDBADMIN on this value.
ENV ORACLE_PWD=${DB_SYS_PWD}

COPY licenses/ /licenses/
COPY --from=install /home/oracle/licenses/ /licenses/
COPY --from=install --chown=oracle:oinstall /opt/oracle/oradata/ /opt/oracle/oradata/

# CMD and HEALTHCHECK come from the base image: runOracle.sh starts the
# prebuilt database, checkDBStatus.sh reports when it is open.
