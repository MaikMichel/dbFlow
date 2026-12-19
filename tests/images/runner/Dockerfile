# Test runner for the dbFlow harness (docs/adr/0006-prebuilt-paired-test-images.md):
# glibc (Debian), bash >= 4, git, curl, jq, zip, sqlplus (Instant Client) and SQLcl (sql).
# Build with tests/images/build.sh; every ARG comes from tests/versions.env.

ARG DEBIAN_TAG
ARG TEMURIN_TAG

# SQLcl needs a JRE: the pinned Temurin build, the same one the DB image uses,
# instead of Debian's openjdk package, which moves with every point release.
FROM eclipse-temurin:${TEMURIN_TAG} AS java

FROM debian:${DEBIAN_TAG}

ARG INSTANTCLIENT_VERSION
ARG INSTANTCLIENT_DIR
ARG SQLCL_VERSION

LABEL org.opencontainers.image.title="dbFlow test runner" \
      org.opencontainers.image.source="https://github.com/MaikMichel/dbFlow" \
      org.opencontainers.image.description="bash, git, curl, jq, rsync, zip, Oracle Instant Client (sqlplus) and SQLcl for the dbFlow tests. Oracle components under the Oracle Free Use Terms, see /licenses/." \
      org.opencontainers.image.licenses="https://www.oracle.com/downloads/licenses/oracle-free-license.html"

SHELL ["/bin/bash", "-o", "pipefail", "-c"]

# hadolint ignore=DL3008
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      bash ca-certificates curl git jq rsync zip unzip libaio1t64 \
 && rm -rf /var/lib/apt/lists/* \
 && ln -s "$(find /usr/lib -name 'libaio.so.1t64' | head -n 1)" /usr/lib/libaio.so.1

COPY --from=java /opt/java/openjdk/ /opt/java/openjdk/

RUN arch="$(dpkg --print-architecture)" \
 && case "${arch}" in \
      amd64) ic_arch=x64 ;; \
      arm64) ic_arch=arm64 ;; \
      *) echo "unsupported architecture ${arch}" >&2; exit 1 ;; \
    esac \
 && base="https://download.oracle.com/otn_software/linux/instantclient/${INSTANTCLIENT_DIR}" \
 && mkdir -p /opt/oracle /tmp/dl \
 && for pkg in basic sqlplus; do \
      curl -fsSL --retry 5 --retry-all-errors -o "/tmp/dl/${pkg}.zip" "${base}/instantclient-${pkg}-linux.${ic_arch}-${INSTANTCLIENT_VERSION}.zip" \
      && unzip -qo "/tmp/dl/${pkg}.zip" -d /opt/oracle \
      || exit 1; \
    done \
 && mv /opt/oracle/instantclient_* /opt/oracle/instantclient \
 && curl -fsSL --retry 5 --retry-all-errors -o /tmp/dl/sqlcl.zip "https://download.oracle.com/otn_software/java/sqldeveloper/sqlcl-${SQLCL_VERSION}.zip" \
 && unzip -qo /tmp/dl/sqlcl.zip -d /opt/oracle \
 && rm -rf /tmp/dl \
 && echo /opt/oracle/instantclient > /etc/ld.so.conf.d/oracle-instantclient.conf \
 && ldconfig

ENV JAVA_HOME=/opt/java/openjdk \
    PATH="/opt/oracle/instantclient:/opt/oracle/sqlcl/bin:/opt/java/openjdk/bin:${PATH}" \
    LANG=C.UTF-8

COPY licenses/ /licenses/

WORKDIR /work
CMD ["bash"]
