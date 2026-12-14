#!/bin/bash
# Runs once at image build time (tests/images/db/Dockerfile): opens the
# prebuilt FREE database, installs APEX, the ORDS schema and utPLSQL into
# FREEPDB1, and shuts the database down cleanly so the datafiles land in the
# image. Versions and passwords arrive as build args from tests/versions.env.
#
# Expects: APEX_VERSION, UTPLSQL_VERSION, ORACLE_PWD (SYS), ORDS_PUBLIC_USER_PWD,
#          APEX_ADMIN_PWD, ORDS_HOME (ords distribution), ORDS_JAVA_HOME (Java 17+ for ORDS),
#          LICENSES_DIR (where third-party licence texts go)

set -o errexit -o nounset -o pipefail

: "${APEX_VERSION:?}" "${UTPLSQL_VERSION:?}" "${ORACLE_PWD:?}" "${ORDS_PUBLIC_USER_PWD:?}" "${APEX_ADMIN_PWD:?}"
: "${ORDS_HOME:?}" "${ORDS_JAVA_HOME:?}" "${LICENSES_DIR:?}"

PDB=FREEPDB1
WORK=/tmp/dbflow-install
mkdir -p "${WORK}"

log() { echo "### $(date +%H:%M:%S) $*"; }

sys_pdb() {
  sqlplus -s -L "sys/${ORACLE_PWD}@//localhost:1521/${PDB} as sysdba"
}

log "Starting the prebuilt database"
"${ORACLE_BASE}/${RUN_FILE}" --nowait

#########################################
log "Installing APEX ${APEX_VERSION}"
curl -fsSL --retry 5 --retry-all-errors -o "${WORK}/apex.zip" "https://download.oracle.com/otn_software/apex/apex_${APEX_VERSION}.zip"
unzip -q "${WORK}/apex.zip" -d "${WORK}"
rm -f "${WORK}/apex.zip"
# images are served by the ORDS image, the DB only needs the install scripts
rm -rf "${WORK}/apex/images"

(cd "${WORK}/apex" && sys_pdb) <<SQL
whenever sqlerror exit failure
@apexins.sql SYSAUX SYSAUX TEMP /i/
SQL

sys_pdb <<SQL
whenever sqlerror exit failure
alter user apex_public_user account unlock;
begin
  apex_instance_admin.set_parameter('IMAGE_PREFIX', '/i/');
  apex_util.set_workspace(p_workspace => 'INTERNAL');
  apex_util.create_user(
    p_user_name                    => 'ADMIN',
    p_email_address                => 'admin@example.com',
    p_web_password                 => '${APEX_ADMIN_PWD}',
    p_developer_privs              => 'ADMIN:CREATE:DATA_LOADER:EDIT:HELP:MONITOR:SQL',
    p_change_password_on_first_use => 'N');
  commit;
end;
/
-- installation sanity check, fails the build if APEX is not valid
declare
  l_status dba_registry.status%type;
begin
  select status into l_status from dba_registry where comp_id = 'APEX';
  if l_status != 'VALID' then
    raise_application_error(-20000, 'APEX registry status is '||l_status);
  end if;
end;
/
SQL
rm -rf "${WORK}/apex"

#########################################
log "Installing the ORDS schema"
# The same ORDS release as the ORDS image; its config is thrown away, the
# ORDS image configures itself against the DB container.
printf '%s\n%s\n' "${ORACLE_PWD}" "${ORDS_PUBLIC_USER_PWD}" | \
  JAVA_HOME="${ORDS_JAVA_HOME}" PATH="${ORDS_JAVA_HOME}/bin:${PATH}" "${ORDS_HOME}/bin/ords" --config "${WORK}/ords-config" install \
    --admin-user SYS \
    --db-hostname localhost --db-port 1521 --db-servicename "${PDB}" \
    --feature-db-api true --feature-rest-enabled-sql true --feature-sdw true \
    --gateway-mode proxied --gateway-user APEX_PUBLIC_USER \
    --log-folder "${WORK}/ords-logs" \
    --password-stdin
rm -rf "${WORK}/ords-config" "${WORK}/ords-logs"

#########################################
log "Installing utPLSQL ${UTPLSQL_VERSION}"
curl -fsSL --retry 5 --retry-all-errors -o "${WORK}/utPLSQL.zip" \
  "https://github.com/utPLSQL/utPLSQL/releases/download/${UTPLSQL_VERSION}/utPLSQL.zip"
unzip -q "${WORK}/utPLSQL.zip" -d "${WORK}"
rm -f "${WORK}/utPLSQL.zip"

(cd "${WORK}/utPLSQL/source" && sys_pdb) <<SQL
whenever sqlerror exit failure
@install_headless.sql
SQL
mkdir -p "${LICENSES_DIR}/utPLSQL"
cp "${WORK}/utPLSQL/LICENSE" "${LICENSES_DIR}/utPLSQL/LICENSE"
rm -rf "${WORK}/utPLSQL"

#########################################
log "Shutting the database down"
sqlplus -s / as sysdba <<SQL
shutdown immediate
exit
SQL
lsnrctl stop >/dev/null || true

rm -rf "${WORK}"
log "Done"
