set define '^'
set concat on
set concat .
set verify off
set timing on;
set serveroutput on;

-- A failing drop stops schema clearing, and with it the init deployment
-- (ADR 0004). Objects that can't be dropped (e.g. AQ queue tables, ORA-24005)
-- have to be removed by hand first.
whenever sqlerror exit failure
whenever oserror exit failure

prompt dropping jobs
Declare
  v_cnt pls_integer := 0;
Begin
  for cur in (
    select 'begin dbms_scheduler.drop_job(job_name => '''||job_creator||'.'||job_name||''', force => true); end;' stmt,
            job_name
      from user_scheduler_jobs j
  )
  loop
    dbms_output.put_line('drop job: '||cur.job_name);
    execute immediate cur.stmt;
    v_cnt := v_cnt + 1;
  end loop;
  dbms_output.put_line('.. ' || v_cnt || ' jobs(s) dropped');
End;
/
prompt dropping objects
declare
  e_history_tracked exception;  -- ORA-55610: Invalid DDL statement on history-tracked table
  e_no_privs        exception;  -- ORA-01031: insufficient privileges
  e_not_found       exception;  -- ORA-00942: table or view does not exist
  pragma exception_init(e_history_tracked, -55610);
  pragma exception_init(e_no_privs,        -1031);
  pragma exception_init(e_not_found,       -942);
begin
  for cur in (
      with candidates as (
          -- LIKE ... ESCAPE instead of a regex: a regex anchor '^' is the
          -- SQL*Plus define character in this script (set define '^').
          select object_type,
                 object_name
            from user_objects
           where object_type in ( 'TABLE', 'VIEW','MATERIALIZED VIEW', 'PACKAGE', 'TYPE', 'PROCEDURE', 'FUNCTION', 'TRIGGER', 'SEQUENCE', 'SYNONYM' )
             and object_name not like 'SYS\_PLSQL\_%' escape '\'
             and object_name not like 'ISEQ$$\_%'    escape '\'
             and object_name not like 'SYS\_FBA\_%'  escape '\'  -- flashback archive internals, removed with NO FLASHBACK ARCHIVE
             -- rest_compile, the endpoint of REST mode, is no project content: in REST
             -- mode this script runs inside it, and dropping the running package
             -- waits on itself (library cache pin) forever
             and object_name not in ('REST_COMPILE', 'REST_COMPILE_CONFIG', 'REST_COMPILE_LOGS')
      ),
      base as (
          select object_type, object_name
            from candidates
          minus -- we have to remove the drop table command for materialized views as they appear twice above
          select 'TABLE', object_name
            from candidates
           where object_type = 'MATERIALIZED VIEW'
      )
      select 'DROP ' || object_type || ' "' || object_name || '"' || decode ( object_type, 'TABLE', ' CASCADE CONSTRAINTS PURGE', 'TYPE', ' force' ) as v_sql,
             object_type,
             object_name
        from base
       order by decode( object_type, 'TRIGGER', 'AAA', object_type ), object_name
  ) loop
    begin
      execute immediate cur.v_sql;
    exception
      when e_history_tracked then
        if cur.object_type != 'TABLE' then
          raise;
        end if;
        -- table is tracked by a flashback archive: disassociate and retry
        dbms_output.put_line('table ' || cur.object_name || ' is tracked by a flashback archive, disabling it');
        begin
          execute immediate 'ALTER TABLE "' || cur.object_name || '" NO FLASHBACK ARCHIVE';
        exception
          when e_no_privs then
            raise_application_error(-20000,
              'Cannot drop ' || cur.object_name || ': disabling its flashback archive requires the '
              || 'FLASHBACK ARCHIVE ADMINISTER system privilege for schema ' || user
              || ' (or run ALTER TABLE ' || user || '."' || cur.object_name || '" NO FLASHBACK ARCHIVE as a privileged user first)', true);
        end;
        execute immediate cur.v_sql;
      when e_not_found then
        -- already gone (e.g. removed together with another object)
        null;
    end;
  end loop;
end;
/

purge recyclebin;

prompt
prompt objects left in schema
select lower(object_type) as object_type, lower(object_name) as object_name
  from user_objects
 order by object_type, object_name;

 prompt done
 prompt
