#!/usr/bin/env bash
# Runs once at image build time (tests/images/db/Dockerfile): opens the
# prebuilt FREE database, installs APEX, the ORDS schema and utPLSQL into
# FREEPDB1, checks all three, and shuts the database down cleanly so the
# datafiles land in the image. Versions and passwords arrive as build args
# from tests/versions.env.
#
# Expects: APEX_VERSION, ORDS_VERSION, UTPLSQL_VERSION, ORACLE_PWD (SYS),
#          ORDS_PUBLIC_USER_PWD, APEX_ADMIN_PWD, ORDS_HOME (ords distribution),
#          ORDS_JAVA_HOME (Java 17+ for ORDS), LICENSES_DIR (where third-party
#          licence texts go)

set -o errexit -o nounset -o pipefail

: "${APEX_VERSION:?}" "${ORDS_VERSION:?}" "${UTPLSQL_VERSION:?}" "${ORACLE_PWD:?}" "${ORDS_PUBLIC_USER_PWD:?}" "${APEX_ADMIN_PWD:?}"
: "${ORDS_HOME:?}" "${ORDS_JAVA_HOME:?}" "${LICENSES_DIR:?}"

PDB=FREEPDB1
ORADATA="${ORACLE_BASE}/oradata"
WORK=/tmp/dbflow-install
mkdir -p "${WORK}"

log() { echo "### $(date +%H:%M:%S) $*"; }
die() { echo "install.sh: $*" >&2; exit 1; }

sys_pdb() {
  sqlplus -s -L "sys/${ORACLE_PWD}@//localhost:1521/${PDB} as sysdba"
}

# FREEPDB1 open READ WRITE and registered with the listener, at most 10 minutes
wait_for_pdb() {
  local mode
  for _ in $(seq 120); do
    mode="$(sqlplus -s -L / as sysdba <<SQL || true
set heading off feedback off pagesize 0
select open_mode from v\$pdbs where name = '${PDB}';
SQL
)"
    if [[ "${mode}" == *"READ WRITE"* ]] && lsnrctl status 2>/dev/null | grep -qi "service \"${PDB}\""; then
      log "${PDB} is open and registered with the listener"
      return 0
    fi
    sleep 5
  done
  die "${PDB} did not open and register with the listener within 10 minutes"
}

# The base image ships the prebuilt database as prebuilt-oradata.tar.gz;
# startPrebuilt.sh (its CMD) expands it into ${ORADATA} while that is empty,
# then hands over to runOracle.sh. The final image takes the expanded
# ${ORADATA}, so its own start skips the expansion.
log "Starting the prebuilt database"
"${ORACLE_BASE}/startPrebuilt.sh" --nowait
wait_for_pdb

# The final image keeps only ${ORADATA}. That is enough only while the base
# image links its spfile, orapw and network config into it.
for config in "${ORACLE_HOME}/dbs" "${ORACLE_HOME}/network/admin/listener.ora"; do
  case "$(readlink -f "${config}")" in
    "${ORADATA}"/*) ;;
    *) die "${config} is not linked into ${ORADATA}, the final image would lose it" ;;
  esac
done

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
SQL
rm -rf "${WORK}/apex"

#########################################
log "Installing the ORDS ${ORDS_VERSION} schema"
# The same ORDS release as the ORDS image; its config is thrown away, the
# ORDS image configures itself against the DB container. In proxied gateway
# mode ORDS reads the gateway user (APEX_PUBLIC_USER) from the DB, so this
# --gateway-user is the one place it is set.
printf '%s\n%s\n' "${ORACLE_PWD}" "${ORDS_PUBLIC_USER_PWD}" | \
  JAVA_HOME="${ORDS_JAVA_HOME}" PATH="${ORDS_JAVA_HOME}/bin:${PATH}" "${ORDS_HOME}/bin/ords" --config "${WORK}/ords-config" install \
    --admin-user SYS \
    --db-hostname localhost --db-port 1521 --db-servicename "${PDB}" \
    --feature-db-api true --feature-rest-enabled-sql true --feature-sdw true \
    --gateway-mode proxied --gateway-user APEX_PUBLIC_USER \
    --log-folder "${WORK}/ords-logs" \
    --password-stdin
rm -rf "${WORK}/ords-config" "${WORK}/ords-logs"

# The installer does not leave ORDS_PUBLIC_USER on the password the ORDS
# image is configured with, and the DEFAULT profile would expire it 180 days
# after the build. Set it here and let it never expire.
sys_pdb <<SQL
whenever sqlerror exit failure
create profile dbflow_test_ords limit password_life_time unlimited;
alter user ords_public_user profile dbflow_test_ords;
alter user ords_public_user identified by "${ORDS_PUBLIC_USER_PWD}" account unlock;
SQL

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
log "Checking APEX, the ORDS schema and utPLSQL"
# fails the build unless all three are installed, valid and the pinned release
sys_pdb <<SQL
whenever sqlerror exit failure
set serveroutput on
declare
  l_value   varchar2(4000);
  l_count   pls_integer;
begin
  select status into l_value from dba_registry where comp_id = 'APEX';
  if l_value != 'VALID' then
    raise_application_error(-20000, 'APEX registry status is '||l_value);
  end if;

  select version into l_value from ords_metadata.ords_version;
  if l_value not like '${ORDS_VERSION}%' then
    raise_application_error(-20000, 'ORDS schema version is '||l_value||', expected ${ORDS_VERSION}');
  end if;

  select count(*) into l_count from ords_metadata.plsql_gateway_config
   where runtime_user = 'ORDS_PUBLIC_USER' and plsql_gateway_user = 'APEX_PUBLIC_USER';
  if l_count = 0 then
    raise_application_error(-20000, 'APEX_PUBLIC_USER is not the PL/SQL gateway user of ORDS_PUBLIC_USER');
  end if;

  -- ut.version() of ut3.ut is invoker rights and SYS grants no INHERIT PRIVILEGES
  -- (ORA-06598); the definer-rights ut_utils holds the same version.
  l_value := ltrim(ut3.ut_utils.gc_version, 'v');
  if l_value not like '${UTPLSQL_VERSION#v}%' then
    raise_application_error(-20000, 'utPLSQL version is '||l_value||', expected ${UTPLSQL_VERSION}');
  end if;

  select count(*) into l_count from dba_users
   where username = 'ORDS_PUBLIC_USER' and account_status = 'OPEN' and expiry_date is null;
  if l_count = 0 then
    raise_application_error(-20000, 'ORDS_PUBLIC_USER is not OPEN or its password expires');
  end if;

  select count(*) into l_count from dba_objects
   where owner in ('ORDS_METADATA', 'UT3') and status != 'VALID';
  if l_count > 0 then
    raise_application_error(-20000, l_count||' invalid objects in ORDS_METADATA and UT3');
  end if;
  dbms_output.put_line('APEX, the ORDS schema and utPLSQL are valid');
end;
/
SQL

echo "select 'ORDS_PUBLIC_USER LOGIN OK' from dual;" \
  | sqlplus -s -L "ords_public_user/${ORDS_PUBLIC_USER_PWD}@//localhost:1521/${PDB}" \
  | grep -q 'ORDS_PUBLIC_USER LOGIN OK' \
  || die "ORDS_PUBLIC_USER cannot log in with ORDS_PUBLIC_USER_PWD"

#########################################
log "Shutting the database down"
sqlplus -s / as sysdba <<SQL
shutdown immediate
exit
SQL
lsnrctl stop >/dev/null || true

rm -rf "${WORK}"
log "Done"
