-- 2 tablespace quotas for ^schema_name
alter user ^schema_name quota unlimited on ^deftablespace;


-- 11 system privileges for ^schema_name
grant create any context to ^schema_name;
grant create any directory to ^schema_name;
grant create any procedure to ^schema_name;
grant create job to ^schema_name;
grant create procedure to ^schema_name;
grant create sequence to ^schema_name;
grant create synonym to ^schema_name;
grant create public synonym to ^schema_name;
grant create table to ^schema_name;
grant create trigger to ^schema_name;
grant create type to ^schema_name;
grant create view to ^schema_name;
grant create session to ^schema_name;

-- 5 object privileges for ^schema_name
grant execute on sys.dbms_crypto to ^schema_name;
grant execute on sys.utl_file to ^schema_name;
grant execute on sys.utl_http to ^schema_name;
grant execute on sys.dbms_rls to ^schema_name;

-- Optional: flashback data archive. Schema clearing (lib/drop_all.sql, init
-- with CLEAR_SCHEMA_ON_INIT=YES) has to disable the archive of a tracked
-- table before it can drop it, and that needs this system privilege. Without
-- it the init deployment stops with ORA-20000 naming the table and this
-- privilege. It is a powerful privilege, so it is not granted by default:
-- uncomment it only for schemas with flashback-archived tables, or let a DBA
-- run ALTER TABLE ... NO FLASHBACK ARCHIVE before the init.
-- grant flashback archive administer to ^schema_name;


prompt **********************************************************************
prompt
prompt