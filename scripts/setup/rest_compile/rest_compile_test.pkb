create or replace package body rest_compile_test is
    --%suite(Tests for rest_compile package)

    -- the session's warning setting before a compile_schema test (#130)
    g_saved_warning_setting varchar2(32767);

    -- request log tests (#132)
    -- known client token of the request log tests (lower case: set_request_token
    -- lowers the header value)
    c_test_token   constant varchar2(64) := 'rc-request-log-test-token';
    c_test_client  constant varchar2(64) := 'dbflow_test_client';
    c_test_ip      constant varchar2(64) := '192.0.2.10';
    -- the spec of rest_compile_config before install_test_token, null if none
    g_saved_config clob;
    -- highest rest_compile_logs id before the suite ran: teardown deletes only
    -- rows after it that the tests wrote, never rows of real requests
    g_log_id_before_suite number;

    g_fixtures constant clob := q'~[
      {
        "name": "collects_plsql_block",
        "expectedCount": 1,
        "lines": [
          "declare",
          "  l_test number := 1;",
          "begin",
          "  null;",
          "end;",
          "/"
        ]
      },
      {
        "name": "collects_nested_anonymous_block",
        "expectedCount": 1,
        "lines": [
          "declare",
          "  l_file_name varchar2(2000) := 'changelog_patch_0.3.0.md';",
          "begin",
          "  declare",
          "    l_version varchar2(100);",
          "  begin",
          "    l_version := substr(l_file_name, instr(l_file_name, '_', 1, 2)+1);",
          "    begin",
          "      null;",
          "    exception",
          "      when dup_val_on_index then",
          "        null;",
          "    end;",
          "  exception",
          "    when others then",
          "      raise;",
          "  end;",
          "  commit;",
          "exception",
          "  when others then",
          "    raise;",
          "end;",
          "/"
        ]
      },
      {
        "name": "collects_cor_terminated_by_slash",
        "expectedCount": 1,
        "lines": [
          "create or replace package p1 is",
          "  procedure x;",
          "end;",
          "/"
        ]
      },
      {
        "name": "only_some_sqlplus",
        "expectedCount": 0,
        "lines": [
          "set define '^'",
          "set concat on",
          "set concat .",
          "set verify off",
          "WHENEVER SQLERROR EXIT SQL.SQLCODE"
        ]
      },
      {
        "name": "two_tables_with_sqlplus_lines",
        "expectedCount": 2,
        "lines": [
          "set define '^'",
          "set concat on",
          "set concat .",
          "set verify off",
          "WHENEVER SQLERROR EXIT SQL.SQLCODE",
          "",
          "define VERSION = '^1'",
          "define MODE = '^2'",
          "set timing on",
          "set trim on",
          "set linesize 2000",
          "set sqlblanklines on",
          "set tab off",
          "set pagesize 9999",
          "set trimspool on",
          "",
          "Prompt .............................................................................. ",
          "Prompt .............................................................................. ",
          "Prompt .. Start Installation for schema: ati ",
          "Prompt ..                       Version: init 0.0.0 ",
          "Prompt .............................................................................. ",
          "set serveroutput on",
          "set scan off",
          "",
          "set scan on",
          "set scan off",
          "Prompt Installing tables ...",
          "Prompt",
          "set define off",
          "Prompt >>> db/ati/tables/test_cases.sql",
          "create table test_cases (",
          "    tca_id              number              not null, -- PK",
          "    tca_tsu_id          number              not null, -- FK to test_suites",
          "    tca_id_attr         number,      -- id attribute from testcase",
          "    tca_id_run          number,      -- id generated per testrun",
          "    tca_name            varchar2(255 char),",
          "    tca_fullname       varchar2(4000 char),",
          "    tca_time            number              default 0,",
          "    tca_status          varchar2(20)        default 'PASS' not null, -- PASS, FAIL, SKIP, TODO",
          "    tca_filename        varchar2(4000 char),",
          "    tca_line            number,",
          "    tca_column          number,",
          "    tca_diag            json, -- Diagnostic info as JSON",
          "    tca_created_at      timestamp                       not null,",
          "    tca_modified_at     timestamp                       not null,",
          "    tca_created_by      varchar2(255)                   not null,",
          "    tca_modified_by     varchar2(255)                   not null",
          ");",
          "",
          "-- File: indexes/primaries/test_cases_tca_id_pk.sql",
          "-- File: constraints/primaries/test_cases_tca_id_pk.sql",
          "-- File: constraints/foreigns/test_cases_tca_tsu_id_fk.sql",
          "-- File: indexes/defaults/test_cases_tca_tsu_id_df.sql",
          "-- File: sources/triggers/test_cases_biu.sql",
          "",
          "Prompt <<< db/ati/tables/test_cases.sql",
          "Prompt >>> db/ati/tables/test_runs.sql",
          "-- drop table test_runs;",
          "",
          "create table test_runs (",
          "    tru_id              number              not null, -- PK",
          "    tru_name            varchar2(255),",
          "    tru_date            timestamp with time zone not null,",
          "    tru_user            varchar2(255),",
          "    tru_machine         varchar2(255),",
          "    tru_os              varchar2(255),",
          "    tru_db_version      varchar2(255),",
          "    tru_apex_version    varchar2(255),",
          "    tru_branch_name     varchar2(255),",
          "    tru_report          clob,",
          "    -- comming from the original reporter",
          "    tru_tests           number          default 0       not null,",
          "    tru_failures        number          default 0       not null,",
          "    tru_assertions      number          default 0       not null,",
          "    tru_skipped         number          default 0       not null,",
          "    -- commint from APEX dev CLI",
          "    tru_asserts_total   number          default 0       not null,",
          "    tru_asserts_passed  number          default 0       not null,",
          "    tru_asserts_failed  number          default 0       not null,",
          "    tru_asserts_skipped number          default 0       not null,",
          "    tru_asserts_todo    number          default 0       not null,",
          "",
          "    tru_direct_suites_total     number          default 0       not null,",
          "    tru_direct_suites_passed    number          default 0       not null,",
          "    tru_direct_suites_failed    number          default 0       not null,",
          "    tru_direct_suites_skipped   number          default 0       not null,",
          "    --tru_direct_suites_todo   number          default 0       not null,",
          "",
          "    tru_time_tests_ms   number          default 0       not null,",
          "    tru_time_overall_ms number          default 0       not null,",
          "    tru_created_at      timestamp                       not null,",
          "    tru_modified_at     timestamp                       not null,",
          "    tru_created_by      varchar2(255)                   not null,",
          "    tru_modified_by     varchar2(255)                   not null",
          ");",
          "",
        ]
      },{
        "name": "two_tables_with_sqlplus_lines_and_a_drop",
        "expectedCount": 3,
        "lines": [
          "set define '^'",
          "set concat on",
          "set concat .",
          "set verify off",
          "WHENEVER SQLERROR EXIT SQL.SQLCODE",
          "",
          "define VERSION = '^1'",
          "define MODE = '^2'",
          "set timing on",
          "set trim on",
          "set linesize 2000",
          "set sqlblanklines on",
          "set tab off",
          "set pagesize 9999",
          "set trimspool on",
          "",
          "Prompt .............................................................................. ",
          "Prompt .............................................................................. ",
          "Prompt .. Start Installation for schema: ati ",
          "Prompt ..                       Version: init 0.0.0 ",
          "Prompt .............................................................................. ",
          "set serveroutput on",
          "set scan off",
          "",
          "set scan on",
          "set scan off",
          "Prompt Installing tables ...",
          "Prompt",
          "set define off",
          "Prompt >>> db/ati/tables/test_cases.sql",
          "create table test_cases (",
          "    tca_id              number              not null, -- PK",
          "    tca_tsu_id          number              not null, -- FK to test_suites",
          "    tca_id_attr         number,      -- id attribute from testcase",
          "    tca_id_run          number,      -- id generated per testrun",
          "    tca_name            varchar2(255 char),",
          "    tca_fullname       varchar2(4000 char),",
          "    tca_time            number              default 0,",
          "    tca_status          varchar2(20)        default 'PASS' not null, -- PASS, FAIL, SKIP, TODO",
          "    tca_filename        varchar2(4000 char),",
          "    tca_line            number,",
          "    tca_column          number,",
          "    tca_diag            json, -- Diagnostic info as JSON",
          "    tca_created_at      timestamp                       not null,",
          "    tca_modified_at     timestamp                       not null,",
          "    tca_created_by      varchar2(255)                   not null,",
          "    tca_modified_by     varchar2(255)                   not null",
          ");",
          "",
          "-- File: indexes/primaries/test_cases_tca_id_pk.sql",
          "-- File: constraints/primaries/test_cases_tca_id_pk.sql",
          "-- File: constraints/foreigns/test_cases_tca_tsu_id_fk.sql",
          "-- File: indexes/defaults/test_cases_tca_tsu_id_df.sql",
          "-- File: sources/triggers/test_cases_biu.sql",
          "",
          "Prompt <<< db/ati/tables/test_cases.sql",
          "Prompt >>> db/ati/tables/test_runs.sql",
          "drop table test_runs;",
          "",
          "create table test_runs (",
          "    tru_id              number              not null, -- PK",
          "    tru_name            varchar2(255),",
          "    tru_date            timestamp with time zone not null,",
          "    tru_user            varchar2(255),",
          "    tru_machine         varchar2(255),",
          "    tru_os              varchar2(255),",
          "    tru_db_version      varchar2(255),",
          "    tru_apex_version    varchar2(255),",
          "    tru_branch_name     varchar2(255),",
          "    tru_report          clob,",
          "    -- comming from the original reporter",
          "    tru_tests           number          default 0       not null,",
          "    tru_failures        number          default 0       not null,",
          "    tru_assertions      number          default 0       not null,",
          "    tru_skipped         number          default 0       not null,",
          "    -- commint from APEX dev CLI",
          "    tru_asserts_total   number          default 0       not null,",
          "    tru_asserts_passed  number          default 0       not null,",
          "    tru_asserts_failed  number          default 0       not null,",
          "    tru_asserts_skipped number          default 0       not null,",
          "    tru_asserts_todo    number          default 0       not null,",
          "",
          "    tru_direct_suites_total     number          default 0       not null,",
          "    tru_direct_suites_passed    number          default 0       not null,",
          "    tru_direct_suites_failed    number          default 0       not null,",
          "    tru_direct_suites_skipped   number          default 0       not null,",
          "    --tru_direct_suites_todo   number          default 0       not null,",
          "",
          "    tru_time_tests_ms   number          default 0       not null,",
          "    tru_time_overall_ms number          default 0       not null,",
          "    tru_created_at      timestamp                       not null,",
          "    tru_modified_at     timestamp                       not null,",
          "    tru_created_by      varchar2(255)                   not null,",
          "    tru_modified_by     varchar2(255)                   not null",
          ");",
          "",
        ]
      },
      {
        "name": "two_alter_tables",
        "expectedCount": 2,
        "lines": [
          "Prompt >>> db/ati/constraints/primaries/test_suites_tsu_id_pk.sql",
          "alter table test_suites add (",
          "  constraint tsu_id_pk",
          "  primary key (tsu_id)",
          "  using index test_suites_tsu_id_pk",
          "  enable validate",
          ");",
          "Prompt <<< db/ati/constraints/primaries/test_suites_tsu_id_pk.sql",
          "set define '^'",
          "Prompt",
          "Prompt",
          "",
          "Prompt Installing constraints/foreigns ...",
          "Prompt",
          "set define off",
          "Prompt >>> db/ati/constraints/foreigns/test_cases_tca_tsu_id_fk.sql",
          "alter table test_cases add (",
          "  constraint test_cases_tca_tsu_id_fk",
          "  foreign key (tca_tsu_id)",
          "  references test_suites (tsu_id)",
          "  on delete cascade",
          "  enable validate",
          ");"
        ]
      },
      {
        "name": "two_specs",
        "expectedCount": 2,
        "lines": [
          "Prompt Installing sources/packages ...",
          "Prompt",
          "set define off",
          "Prompt >>> db/ati/sources/packages/app_interface.pks",
          "create or replace package app_interface is",
          "  function generate_page_link ( p_app_page_id      in number,",
          "                                  p_app_user         in varchar2 default sys_context('apex$session','app_user'),",
          "                                  p_checksum_type    in varchar2 default 'SESSION',",
          "                                  p_page_item_names  in APEX_T_VARCHAR2 default null,",
          "                                  p_page_item_values in APEX_T_VARCHAR2 default null) return varchar2;",
          "",
          "  function get_diagnostic_info_md(p_tca_id in test_cases.tca_id%type) return clob;",
          "  function get_lang_from_file(p_file_name in varchar2) return varchar2;",
          "  function get_skip_info_md(p_tsu_id in test_suites.tsu_id%type) return clob;",
          "",
          "  procedure clear_region_sort_preferences(p_app_id           in number,",
          "                                          p_page_id          in number,",
          "                                          p_region_static_id in varchar2);",
          "end;",
          "/",
          "",
          "Prompt <<< db/ati/sources/packages/app_interface.pks",
          "Prompt >>> db/ati/sources/packages/ati_page_helpers.pks",
          "create or replace package ati_page_helpers is",
          "    type t_numbers is table of number;",
          "",
          "    function selected_pk_num(p_app_id           in number,",
          "                            p_page_id          in number,",
          "                            p_region_static_id in varchar2,",
          "                            p_pk_column        in varchar2)",
          "                            return                t_numbers pipelined;",
          "",
          "    function region_has_rows(p_app_id           in number,",
          "                            p_page_id          in number,",
          "                            p_region_static_id in varchar2)",
          "                            return                boolean;",
          "end;",
          "/",
        ]
      },
      {
        "name": "three_anonymous_blocks",
        "expectedCount": 3,
        "lines": [
          "begin",
          "  null;",
          "end;",
          "/",
          "",
          "begin",
          "  if 1/2 > 0 then null; end if;",
          "end;",
          "/",
          "",
          "begin",
          "  if 1/0 > 0 then null; end if;",
          "end;",
          "/",
        ]
      },
      {
        "name": "multiple_procedures_in_declare_block",
        "expectedCount": 1,
        "lines": [
          "declare",
          "  l_cnt pls_integer := 0;",
          "",
          "  procedure drop_object(p_type in varchar2, p_name in varchar2, p_extra in varchar2 default null) is",
          "    l_exists pls_integer := 0;",
          "  begin",
          "    select count(*)",
          "      into l_exists",
          "      from user_objects",
          "     where object_type = p_type",
          "       and object_name = upper(p_name);",
          "",
          "    if l_exists > 0 then",
          "      dbms_output.put_line('drop ' || lower(p_type) || ': ' || lower(p_name));",
          "      execute immediate 'drop ' || p_type || ' ' || p_name || nvl(p_extra, '');",
          "      l_cnt := l_cnt + 1;",
          "    else",
          "      dbms_output.put_line('skip ' || lower(p_type) || ': ' || lower(p_name));",
          "    end if;",
          " end;",
          "",
          "    procedure drop_job(p_job_name in varchar2) is",
          "        l_exists pls_integer := 0;",
          "    begin",
          "        select count(*)",
          "          into l_exists",
          "          from user_scheduler_jobs",
          "         where upper(job_name) = upper(p_job_name);",
          "",
          "        if l_exists > 0 then",
          "            dbms_output.put_line('drop job: '||user||'.'||p_job_name);",
          "            execute immediate 'begin dbms_scheduler.drop_job(job_name => '''||user||'.'||p_job_name||''', force => true); end;';",
          "            l_cnt := l_cnt + 1;",
          "        else",
          "            dbms_output.put_line('skip job: '||user||'.'||p_job_name);",
          "        end if;",
          "    end;",
          "begin",
          "    -- views",
          "    drop_object('VIEW', 'v_test');",
          "",
          "    dbms_output.put_line('.. ' || l_cnt || ' object(s) dropped');",
          "end;",
          "/",
        ]
      },
      {
        "name": "package_body",
        "expectedCount": 1,
        "lines": [
            "create or replace package body this_is_my_test is",
            "  function get_some(p_p1 in vachar2,",
            "                    p_p2 in number)",
            "                    return number is",
            "     l_local_var number;",
            "     function nested_one return_number is",
            "     begin",
            "       return 123;",
            "     end;",
            "  begin",
            "     return 1;",
            "  end;",
            "  procedure set_some(p_p1 in vachar2,",
            "                    p_p2 in number)",
            "     l_local_var number;",
            "     function nested_one return_number is",
            "     begin",
            "       return 123;",
            "     end;",
            "  begin",
            "     null",
            "  end;",
            "begin",
            "  call_my_proc;",
            "  begin",
            "    null;",
            "  end;",
            "end;",
            "/",
        ]
      },
      {
        "name": "package_body_nested_named_end",
        "expectedCount": 1,
        "lines": [
          "create or replace package body this_is_my_test is",
          "  procedure p is",
          "    function local_fn return number is",
          "    begin",
          "      return 1;",
          "    end local_fn;",
          "  begin",
          "    null;",
          "  end p;",
          "begin",
          "  p;",
          "end this_is_my_test;",
          "/"
        ]
      },
      {
        "name": "package_body_local_if_loop",
        "expectedCount": 1,
        "lines": [
          "create or replace package body this_is_my_test is",
          "  procedure p is",
          "  begin",
          "    for i in 1 .. 2 loop",
          "      if i > 0 then",
          "        null;",
          "      end if;",
          "    end loop;",
          "  end p;",
          "begin",
          "  p;",
          "end this_is_my_test;",
          "/"
        ]
      },
      {
        "name": "exec_lines_as_plsql_blocks",
        "expectedCount": 2,
        "lines": [
          "exec dbms_utility.compile_schema(schema => user, compile_all => false);",
          "exec dbms_session.reset_package"
        ]
      },
      {
        "name": "parse_not_trimmed_lines",
        "expectedCount": 1,
        "lines": [
            "      set serveroutput on;",
            "      set define off;",
            "      Declare",
            "        v_application_id  apex_application_build_options.application_id%type := 12120 + 0;",
            "        v_workspace_id    apex_workspaces.workspace_id%type;",
            "      Begin",
            "        select workspace_id",
            "          into v_workspace_id",
            "          from apex_workspaces",
            "          where workspace = upper('APEX_DX');",
            "",
            "        apex_application_install.set_workspace_id(v_workspace_id);",
            "        apex_util.set_security_group_id(p_security_group_id => apex_application_install.get_workspace_id);",
            "",
            "        apex_util.set_application_status(p_application_id     => v_application_id,",
            "                                          p_application_status => 'UNAVAILABLE',",
            "                                          p_unavailable_value  => 'under maintence' );",
            "",
            "        dbms_output.put_line('.. APP: '|| v_application_id || ' has been disabled');",
            "",
            "        -- check translated Applications additionally",
            "        for cur in ( select translated_application_id, translated_app_language",
            "                       from apex_application_trans_map",
            "                      where primary_application_id = v_application_id",
            "                      order by translated_application_id)",
            "        loop",
            "          begin",
            "            apex_util.set_application_status(p_application_id     => cur.translated_application_id,",
            "                                             p_application_status => 'UNAVAILABLE',",
            "                                             p_unavailable_value  => 'under maintence' );",
            "            dbms_output.put_line('.... Translated APP: '|| cur.translated_application_id || ' (' || cur.translated_app_language || ') has been disabled');",
            "          exception",
            "            when others then",
            "              if sqlerrm like '%Application not found%' then",
            "                dbms_output.put_line( 'Application: '||upper(cur.translated_application_id)||' probably not published!');",
            "              else",
            "                raise;",
            "              end if;",
            "          end;",
            "        end loop;",
            "      Exception",
            "        when no_data_found then",
            "          dbms_output.put_line('Workspace: '||upper('APEX_DX')||' not found!');",
            "        when others then",
            "          if sqlerrm like '%Application not found%' then",
            "            dbms_output.put_line('Application: '||upper(v_application_id)||' not found!');",
            "          else",
            "            raise;",
            "          end if;",
            "End;",
            "/"

        ]
      },
    ]~';

    function join_json_lines(p_json clob, p_name varchar2) return clob is
  l_script clob;
begin
  dbms_lob.createtemporary(l_script, true);

  for r in (
    select jt.line_no, jt.line_txt
    from json_table(
           p_json format json,
           '$[*]'
           columns
             name varchar2(200) path '$.name',
             nested path '$.lines[*]'
               columns (
                 line_no  for ordinality,
                 line_txt varchar2(4000) path '$'
               )
         ) jt
    where jt.name = p_name
    order by jt.line_no
  ) loop
    dbms_lob.append(l_script, to_clob(r.line_txt || chr(10)));
  end loop;

  return l_script;
end;

    function clob_to_blob_utf8(p_clob in clob) return blob is
      l_blob         blob;
      l_dest_offset  integer := 1;
      l_src_offset   integer := 1;
      l_lang_context integer := dbms_lob.default_lang_ctx;
      l_warning      integer;
    begin
      dbms_lob.createtemporary(l_blob, true);

      if p_clob is not null and dbms_lob.getlength(p_clob) > 0 then
        dbms_lob.converttoblob(dest_lob     => l_blob,
                               src_clob     => p_clob,
                               amount       => dbms_lob.lobmaxsize,
                               dest_offset  => l_dest_offset,
                               src_offset   => l_src_offset,
                               blob_csid    => nls_charset_id('AL32UTF8'),
                               lang_context => l_lang_context,
                               warning      => l_warning);
      end if;

      return l_blob;
    end;

    function create_zip_payload(p_file_name          in varchar2,
                                p_file_content       in clob,
                                p_second_file_name   in varchar2 default null,
                                p_second_file_content in clob default null) return blob is
      l_zip_blob blob;
    begin
      dbms_lob.createtemporary(l_zip_blob, true);

      apex_zip.add_file(p_zipped_blob => l_zip_blob,
                        p_file_name   => p_file_name,
                        p_content     => clob_to_blob_utf8(p_file_content));

      if p_second_file_name is not null then
        apex_zip.add_file(p_zipped_blob => l_zip_blob,
                          p_file_name   => p_second_file_name,
                          p_content     => clob_to_blob_utf8(p_second_file_content));
      end if;

      apex_zip.finish(p_zipped_blob => l_zip_blob);
      return l_zip_blob;
    end;

    function json_value_varchar2(p_json in json_object_t,
                                 p_path in varchar2) return varchar2 is
      l_info json_object_t;
    begin
      case p_path
        when '$.success' then
          if p_json.get_boolean('success') then
            return 'true';
          end if;
          return 'false';
        when '$.file_name' then
          return p_json.get_string('file_name');
        when '$.is_zip' then
          if p_json.get_boolean('is_zip') then
            return 'true';
          end if;
          return 'false';
        when '$.message' then
          return p_json.get_string('message');
        when '$.error' then
          -- a reason phrase in rejections, a boolean in script errors
          if p_json.get('error') is null then
            return null;
          elsif p_json.get('error').is_boolean then
            return case when p_json.get_boolean('error') then 'true' else 'false' end;
          end if;
          return p_json.get_string('error');
        when '$.status' then
          return to_char(p_json.get_number('status'));
        when '$.workspace' then
          return p_json.get_string('workspace');
        when '$.schema' then
          return p_json.get_string('schema');
        when '$.info.total_statements' then
          l_info := treat(p_json.get_object('info') as json_object_t);
          return to_char(l_info.get_number('total_statements'));
        else
          raise_application_error(-20020, 'Unsupported JSON path in test helper: ' || p_path);
      end case;
    end;

    -- drops the tables RC_AB_T1 .. RC_AB_T9 the anonymous block tests
    -- (#103) create
    procedure drop_rc_ab_tables is
    begin
      for t in (select table_name from user_tables where regexp_like(table_name, '^RC_AB_T[0-9]$')) loop
        execute immediate 'drop table ' || t.table_name || ' purge';
      end loop;
    end;

    --%test(runs json fixtures)
  procedure run_all is
begin
  for c in (
    select name, expectedCount
    from json_table(
           g_fixtures format json,
           '$[*]'
           columns
             name          varchar2(200) path '$.name',
             expectedCount number        path '$.expectedCount'
         )
  ) loop
    declare
      l_script clob := join_json_lines(g_fixtures, c.name);
      l_stmts  rest_compile.t_statement_list;
    begin
      l_stmts := rest_compile.split_into_statements(l_script);

      ut.expect(l_stmts.count).to_equal(c.expectedCount);
      if l_stmts.count != c.expectedCount then
        ut.fail('Case "'||c.name||'": expected '||c.expectedCount||' statements, got '||l_stmts.count);
        if l_stmts.count > 0 then
          for i in l_stmts.first .. l_stmts.last loop
            dbms_output.put_line('AAA('||i||': ' || l_stmts(i).stmt_text);
          end loop;
        end if;
      end if;
    end;
  end loop;
end;

    procedure setup_suite is
    begin
        select nvl(max(rcl_id), 0) into g_log_id_before_suite from rest_compile_logs;
    end;

    -- the request log tests write their rows with the remote address
    -- c_test_ip (TEST-NET-1, never a real client) through init_owa
    procedure teardown_test is
    begin
        delete from rest_compile_logs
         where rcl_id > g_log_id_before_suite
           and rcl_remote_ip = c_test_ip;
        commit;
    end;

    procedure null_returns_empty_clob is
        l_result clob;
    begin
        l_result := rest_compile.normalize_input(null);

        -- empty_clob() => Länge 0
        ut.expect(dbms_lob.getlength(l_result)).to_equal(0);
    end;


    procedure normalizes_newlines is
        l_in     clob;
        l_expect clob;
        l_result clob;
    begin
        -- CRLF und CR werden zu LF normalisiert; am Ende genau ein LF
        l_in     := to_clob('a' || chr(13)||chr(10) || 'b' || chr(13) || 'c');
        l_expect := to_clob('a' || chr(10) || 'b' || chr(10) || 'c' || chr(10));

        l_result := rest_compile.normalize_input(l_in);

        ut.expect(l_result).to_equal(l_expect);
    end;


    procedure trims_and_appends_one_lf is
        l_in     clob;
        l_expect clob;
        l_result clob;
    begin
        -- trailing LF + spaces + tab + LF werden entfernt,
        -- danach wird genau ein LF angehängt
        l_in     := to_clob('x' || chr(10) || 'y' || chr(10) || ' ' || chr(9) || chr(10));
        l_expect := to_clob('x' || chr(10) || 'y' || chr(10));

        l_result := rest_compile.normalize_input(l_in);

        ut.expect(l_result).to_equal(l_expect);
    end;


    -------------


    procedure null_returns_empty is
        l_lines rest_compile.t_array;
    begin
        l_lines := rest_compile.clob_to_lines(null);

        ut.expect(l_lines.count).to_equal(0);
    end;


    procedure single_line_no_lf is
        l_lines rest_compile.t_array;
    begin
        l_lines := rest_compile.clob_to_lines(to_clob('abc'));

        ut.expect(l_lines.count).to_equal(1);
        ut.expect(l_lines(1)).to_equal('abc');
    end;


    procedure two_lines_with_lf is
        l_lines rest_compile.t_array;
    begin
        l_lines := rest_compile.clob_to_lines(to_clob('a' || chr(10) || 'b'));

        ut.expect(l_lines.count).to_equal(2);
        ut.expect(l_lines(1)).to_equal('a');
        ut.expect(l_lines(2)).to_equal('b');
    end;


    procedure empty_line_in_between is
        l_lines rest_compile.t_array;
    begin
        l_lines := rest_compile.clob_to_lines(to_clob('a' || chr(10) || chr(10) || 'b'));

        ut.expect(l_lines.count).to_equal(3);
        ut.expect(l_lines(1)).to_equal('a');
        ut.expect(l_lines(2)).to_equal('');
        ut.expect(l_lines(3)).to_equal('b');
    end;




    ------

    procedure null_and_blank is
  begin
    ut.expect( rest_compile.is_sqlplus_command(null) ).to_be_true;
    ut.expect( rest_compile.is_sqlplus_command('') ).to_be_true;
    ut.expect( rest_compile.is_sqlplus_command('   ') ).to_be_true;
  end;

  procedure directives_are_true is
  begin
    -- PROMPT
    ut.expect( rest_compile.is_sqlplus_command('prompt hello') ).to_be_true;
    ut.expect( rest_compile.is_sqlplus_command('  ProMpT hello') ).to_be_true;

    -- SET
    ut.expect( rest_compile.is_sqlplus_command('set echo on') ).to_be_true;
    ut.expect( rest_compile.is_sqlplus_command('   SET serveroutput on') ).to_be_true;

    -- DEFINE / UNDEFINE
    ut.expect( rest_compile.is_sqlplus_command('define x=1') ).to_be_true;
    ut.expect( rest_compile.is_sqlplus_command('undefine x') ).to_be_true;

    -- WHENEVER
    ut.expect( rest_compile.is_sqlplus_command('whenever sqlerror exit failure') ).to_be_true;

    -- SPOOL
    ut.expect( rest_compile.is_sqlplus_command('spool out.log') ).to_be_true;

    -- COLUMN / COL
    ut.expect( rest_compile.is_sqlplus_command('column col1 format a10') ).to_be_true;
    ut.expect( rest_compile.is_sqlplus_command('col col1 for a10') ).to_be_true;

    -- ACCEPT
    ut.expect( rest_compile.is_sqlplus_command('accept p_x prompt ''x:''') ).to_be_true;

    -- HOST
    ut.expect( rest_compile.is_sqlplus_command('host dir') ).to_be_true;

    -- REM / REMARK
    ut.expect( rest_compile.is_sqlplus_command('rem this is a comment') ).to_be_true;
    ut.expect( rest_compile.is_sqlplus_command('remark this is a comment') ).to_be_true;
  end;

  procedure non_directives_are_false is
  begin
    -- regular SQL should not be ignored
    ut.expect( rest_compile.is_sqlplus_command('select 1 from dual;') ).to_be_false;
    ut.expect( rest_compile.is_sqlplus_command('  insert into t(x) values (1);') ).to_be_false;

    -- slash line should NOT be ignored by this function per your comment
    ut.expect( rest_compile.is_sqlplus_command('/') ).to_be_false;
    ut.expect( rest_compile.is_sqlplus_command('   /') ).to_be_false;

    -- tricky: starts with keyword but not the pattern "KEYWORD<space>"
    ut.expect( rest_compile.is_sqlplus_command('promptx') ).to_be_false; -- no trailing space => does not match 'PROMPT %'
    ut.expect( rest_compile.is_sqlplus_command('setx') ).to_be_false;    -- no trailing space => does not match 'SET %'
  end;

  procedure prefix_boundary_cases is
  begin
    -- Ensure "SET " doesn't accidentally match other tokens
    ut.expect( rest_compile.is_sqlplus_command('setx echo on') ).to_be_false;
    ut.expect( rest_compile.is_sqlplus_command('setup something') ).to_be_false;

    -- Ensure "COL " doesn't match "COLUMN" unless explicitly handled (it is handled via COLUMN %)
    ut.expect( rest_compile.is_sqlplus_command('color red') ).to_be_false;

    -- Ensure leading spaces are ok (ltrim)
    ut.expect( rest_compile.is_sqlplus_command('   rem comment') ).to_be_true;
  end;

    ------
      procedure creates_and_appends_first_line is
    l_clob clob;
  begin
    rest_compile.clob_append_line(l_clob, 'abc');

    ut.expect(l_clob).to_be_not_null;
    ut.expect(dbms_lob.istemporary(l_clob)).to_equal(1);
    ut.expect(dbms_lob.substr(l_clob, 32767, 1)).to_equal('abc' || chr(10));

    -- cleanup
    if dbms_lob.istemporary(l_clob) = 1 then
      dbms_lob.freetemporary(l_clob);
    end if;
  end;

  procedure appends_multiple_lines is
    l_clob clob;
  begin
    rest_compile.clob_append_line(l_clob, 'line1');
    rest_compile.clob_append_line(l_clob, 'line2');
    rest_compile.clob_append_line(l_clob, 'line3');

    ut.expect(dbms_lob.substr(l_clob, 32767, 1))
      .to_equal('line1' || chr(10) || 'line2' || chr(10) || 'line3' || chr(10));

    -- cleanup
    if dbms_lob.istemporary(l_clob) = 1 then
      dbms_lob.freetemporary(l_clob);
    end if;
  end;

  procedure appends_empty_line is
    l_clob clob;
  begin
    rest_compile.clob_append_line(l_clob, '');

    ut.expect(dbms_lob.substr(l_clob, 32767, 1)).to_equal(chr(10));

    -- cleanup
    if dbms_lob.istemporary(l_clob) = 1 then
      dbms_lob.freetemporary(l_clob);
    end if;
  end;

  procedure appends_null_line_as_newline is
    l_clob clob;
  begin
    -- In PL/SQL, NULL || 'x' yields 'x', so p_line||chr(10) becomes chr(10)
    rest_compile.clob_append_line(l_clob, null);

    ut.expect(dbms_lob.substr(l_clob, 32767, 1)).to_equal(chr(10));

    -- cleanup
    if dbms_lob.istemporary(l_clob) = 1 then
      dbms_lob.freetemporary(l_clob);
    end if;
  end;

    ------
  procedure ignores_sqlplus_directives is
    l_script clob;
    l_stmts  rest_compile.t_statement_list;
  begin
    l_script :=
         to_clob('PROMPT hello' || chr(10) ||
                 'SET DEFINE OFF' || chr(10) ||
                 'DEFINE X = 1' || chr(10) ||
                 'create table t1 (c number);' || chr(10));

    l_stmts := rest_compile.split_into_statements(l_script);

    ut.expect(l_stmts.count).to_equal(1);
    ut.expect(dbms_lob.instr(l_stmts(1).stmt_text, 'create table t1', 1, 1)).to_be_greater_than(0);
  end;


  procedure splits_simple_ddl is
    l_script clob;
    l_stmts  rest_compile.t_statement_list;
  begin
    l_script :=
      to_clob('create table t1 (c number);' || chr(10) ||
              'alter table t1 add (c2 varchar2(10));' || chr(10));

    l_stmts := rest_compile.split_into_statements(l_script);

    ut.expect(l_stmts.count).to_equal(2);
    ut.expect(dbms_lob.instr(l_stmts(1).stmt_text, 'create table t1', 1, 1)).to_be_greater_than(0);
    ut.expect(dbms_lob.instr(l_stmts(2).stmt_text, 'alter table t1', 1, 1)).to_be_greater_than(0);
  end;


  procedure collects_plsql_block is
    l_script clob;
    l_stmts  rest_compile.t_statement_list;
  begin
    l_script :=
      to_clob('declare' || chr(10) ||
              '  l_test number := 1;' || chr(10) ||
              'begin' || chr(10) ||
              '  dbms_output.put_line(l_test);' || chr(10) ||
              'end;' || chr(10) ||
              '/' || chr(10));

    l_stmts := rest_compile.split_into_statements(l_script);
    ut.expect(l_stmts.count).to_equal(1);
    ut.expect(l_stmts(1).stmt_type).to_equal('PLSQL');
    ut.expect(dbms_lob.instr(l_stmts(1).stmt_text, 'declare', 1, 1)).to_be_greater_than(0);
    ut.expect(dbms_lob.instr(l_stmts(1).stmt_text, 'end;', 1, 1)).to_be_greater_than(0);
  end;

  procedure collects_local_function_before_outer_begin is
    l_script clob;
    l_stmts  rest_compile.t_statement_list;
  begin
    l_script :=
      to_clob('declare' || chr(10) ||
              '  function f return number is' || chr(10) ||
              '  begin' || chr(10) ||
              '    return 1;' || chr(10) ||
              '  end;' || chr(10) ||
              'begin' || chr(10) ||
              '  dbms_output.put_line(f);' || chr(10) ||
              'end;' || chr(10) ||
              '/' || chr(10) ||
              'select 1 from dual;' || chr(10));

    l_stmts := rest_compile.split_into_statements(l_script);
    ut.expect(l_stmts.count).to_equal(2);
    ut.expect(dbms_lob.instr(l_stmts(1).stmt_text, 'function f', 1, 1)).to_be_greater_than(0);
    ut.expect(dbms_lob.instr(l_stmts(1).stmt_text, 'put_line(f)', 1, 1)).to_be_greater_than(0);
  end;

  procedure collects_nested_anonymous_block is
    l_script clob;
    l_stmts  rest_compile.t_statement_list;
  begin
    l_script :=
      to_clob('declare' || chr(10) ||
              '  l_file_name varchar2(2000) := ''changelog_patch_0.3.0.md'';' || chr(10) ||
              'begin' || chr(10) ||
              '  declare' || chr(10) ||
              '    l_version varchar2(100);' || chr(10) ||
              '  begin' || chr(10) ||
              '    l_version := substr(l_file_name, instr(l_file_name, ''_'', 1, 2)+1);' || chr(10) ||
              '    begin' || chr(10) ||
              '      null;' || chr(10) ||
              '    exception' || chr(10) ||
              '      when dup_val_on_index then' || chr(10) ||
              '        null;' || chr(10) ||
              '    end;' || chr(10) ||
              '  exception' || chr(10) ||
              '    when others then' || chr(10) ||
              '      raise;' || chr(10) ||
              '  end;' || chr(10) ||
              '  commit;' || chr(10) ||
              'exception' || chr(10) ||
              '  when others then' || chr(10) ||
              '    raise;' || chr(10) ||
              'end;' || chr(10) ||
              '/' || chr(10));

    l_stmts := rest_compile.split_into_statements(l_script);

    ut.expect(l_stmts.count).to_equal(1);
    ut.expect(dbms_lob.instr(l_stmts(1).stmt_text, 'when dup_val_on_index then', 1, 1)).to_be_greater_than(0);
    ut.expect(dbms_lob.instr(l_stmts(1).stmt_text, 'commit;', 1, 1)).to_be_greater_than(0);
    ut.expect(dbms_lob.instr(l_stmts(1).stmt_text, 'exception', 1, 2)).to_be_greater_than(0);
    ut.expect(dbms_lob.instr(l_stmts(1).stmt_text, chr(10) || '/' || chr(10), 1, 1)).to_equal(0);
  end;


  procedure collects_cor_terminated_by_slash is
    l_script clob;
    l_stmts  rest_compile.t_statement_list;
  begin
    l_script :=
      to_clob('create or replace package p1 is' || chr(10) ||
              '  procedure x;' || chr(10) ||
              'end;' || chr(10) ||
              '/' || chr(10));

    l_stmts := rest_compile.split_into_statements(l_script);

    ut.expect(l_stmts.count).to_equal(1);
    ut.expect(dbms_lob.instr(l_stmts(1).stmt_text, 'create or replace package p1', 1, 1)).to_be_greater_than(0);
    ut.expect(dbms_lob.instr(l_stmts(1).stmt_text, 'end;', 1, 1)).to_be_greater_than(0);

    -- Ensure "/" itself is not part of the statement text
    ut.expect(dbms_lob.instr(l_stmts(1).stmt_text, chr(10) || '/' || chr(10), 1, 1)).to_equal(0);
  end;

  procedure collects_simple_ddl_terminated_by_slash is
    l_script clob;
    l_stmts  rest_compile.t_statement_list;
  begin
    l_script :=
      to_clob('create unique index rc_simple_ddl_slash_i1 on rc_simple_ddl_slash_t' || chr(10) ||
              '  (id)' || chr(10) ||
              '/' || chr(10));

    l_stmts := rest_compile.split_into_statements(l_script);

    ut.expect(l_stmts.count).to_equal(1);
    ut.expect(dbms_lob.instr(l_stmts(1).stmt_text, 'create unique index rc_simple_ddl_slash_i1', 1, 1)).to_be_greater_than(0);
    ut.expect(dbms_lob.instr(l_stmts(1).stmt_text, chr(10) || '/' || chr(10), 1, 1)).to_equal(0);
  end;


  procedure ignores_semicolon_in_string is
    l_script clob;
    l_stmts  rest_compile.t_statement_list;
  begin
    l_script :=
      to_clob('declare' || chr(10) ||
              'begin' || chr(10) ||
              '  dbms_output.put_line(''a;b;c'');' || chr(10) ||
              'end;' || chr(10) ||
              '/' || chr(10));

    l_stmts := rest_compile.split_into_statements(l_script);

    ut.expect(l_stmts.count).to_equal(1);
    ut.expect(l_stmts(1).stmt_type).to_equal('PLSQL');
    ut.expect(dbms_lob.instr(l_stmts(1).stmt_text, '''a;b;c''', 1, 1)).to_be_greater_than(0);
    ut.expect(dbms_lob.instr(l_stmts(1).stmt_text, 'end;', 1, 1)).to_be_greater_than(0);
  end;

  procedure ignores_semicolon_in_quoted_string is
    l_script clob;
    l_stmts  rest_compile.t_statement_list;
  begin
    l_script :=
      to_clob(q'~declare
              begin
                dbms_output.put_line('a;b;c');
                dbms_output.put_line('a;b;c');
              end;
              /~');

    l_stmts := rest_compile.split_into_statements(l_script);

    ut.expect(l_stmts.count).to_equal(1);
    ut.expect(l_stmts(1).stmt_type).to_equal('PLSQL');
    ut.expect(dbms_lob.instr(l_stmts(1).stmt_text, '''a;b;c''', 1, 1)).to_be_greater_than(0);
    ut.expect(dbms_lob.instr(l_stmts(1).stmt_text, 'end;', 1, 1)).to_be_greater_than(0);
  end;

  procedure ignores_semicolon_in_block_comment is
    l_script clob;
    l_stmts  rest_compile.t_statement_list;
  begin
    l_script :=
      to_clob('create table t2 (' || chr(10) ||
              '  c number /* this ; is inside comment */' || chr(10) ||
              ');' || chr(10));

    l_stmts := rest_compile.split_into_statements(l_script);

    ut.expect(l_stmts.count).to_equal(1);
    ut.expect(dbms_lob.instr(l_stmts(1).stmt_text, 'create table t2', 1, 1)).to_be_greater_than(0);
  end;

  procedure ignores_semicolon_in_line_comment is
    l_script clob;
    l_stmts  rest_compile.t_statement_list;
  begin
    l_script :=
      to_clob('create table t2 (' || chr(10) ||
              '  c number -- this ; is inside comment' || chr(10) ||
              ');' || chr(10));

    l_stmts := rest_compile.split_into_statements(l_script);

    ut.expect(l_stmts.count).to_equal(1);
    ut.expect(dbms_lob.instr(l_stmts(1).stmt_text, 'create table t2', 1, 1)).to_be_greater_than(0);
  end;

  procedure collects_anonymous_block_with_multiline_comment is
    l_script clob;
    l_stmts  rest_compile.t_statement_list;
  begin
    l_script :=
      to_clob('declare' || chr(10) ||
              '  l_value number := 1;' || chr(10) ||
              'begin' || chr(10) ||
              '  /*' || chr(10) ||
              '    ------- TEMPLATE END -------' || chr(10) ||
              '    keep this text inside the comment block' || chr(10) ||
              '  */' || chr(10) ||
              '  l_value := l_value + 1;' || chr(10) ||
              '  commit;' || chr(10) ||
              'exception' || chr(10) ||
              '  when others then' || chr(10) ||
              '    raise;' || chr(10) ||
              'end;' || chr(10) ||
              '/' || chr(10));

    l_stmts := rest_compile.split_into_statements(l_script);

    ut.expect(l_stmts.count).to_equal(1);
    ut.expect(dbms_lob.instr(l_stmts(1).stmt_text, 'TEMPLATE END', 1, 1)).to_be_greater_than(0);
    ut.expect(dbms_lob.instr(l_stmts(1).stmt_text, 'commit;', 1, 1)).to_be_greater_than(0);
    ut.expect(dbms_lob.instr(l_stmts(1).stmt_text, 'exception', 1, 1)).to_be_greater_than(0);
    ut.expect(dbms_lob.instr(l_stmts(1).stmt_text, chr(10) || '/' || chr(10), 1, 1)).to_equal(0);
  end;

  procedure collects_nested_block_after_line_comment is
    l_script clob;
    l_stmts  rest_compile.t_statement_list;
  begin
    l_script :=
      to_clob('declare' || chr(10) ||
              '  l_file_name varchar2(2000) := ''changelog_patch_0.3.0.md'';' || chr(10) ||
              'begin' || chr(10) ||
              '  declare' || chr(10) ||
              '    l_version varchar2(100);' || chr(10) ||
              '  begin' || chr(10) ||
              '    l_version := substr(l_file_name, instr(l_file_name, ''_'', 1, 2)+1);' || chr(10) ||
              '    -- simulate changelog upload block' || chr(10) ||
              '    begin' || chr(10) ||
              '      null;' || chr(10) ||
              '    exception' || chr(10) ||
              '      when dup_val_on_index then' || chr(10) ||
              '        null;' || chr(10) ||
              '    end;' || chr(10) ||
              '  exception' || chr(10) ||
              '    when others then' || chr(10) ||
              '      raise;' || chr(10) ||
              '  end;' || chr(10) ||
              '  commit;' || chr(10) ||
              'exception' || chr(10) ||
              '  when others then' || chr(10) ||
              '    raise;' || chr(10) ||
              'end;' || chr(10) ||
              '/' || chr(10));

    l_stmts := rest_compile.split_into_statements(l_script);

    ut.expect(l_stmts.count).to_equal(1);
    ut.expect(dbms_lob.instr(l_stmts(1).stmt_text, 'simulate changelog upload block', 1, 1)).to_be_greater_than(0);
    ut.expect(dbms_lob.instr(l_stmts(1).stmt_text, 'commit;', 1, 1)).to_be_greater_than(0);
    ut.expect(dbms_lob.instr(l_stmts(1).stmt_text, 'exception', 1, 2)).to_be_greater_than(0);
  end;

  procedure skips_leading_multiline_comment_before_statement is
    l_script clob;
    l_stmts  rest_compile.t_statement_list;
  begin
    l_script :=
      to_clob('/*' || chr(10) ||
              '  ------- TEMPLATE END -------' || chr(10) ||
              '  comment before the first statement' || chr(10) ||
              '*/' || chr(10) ||
              'create table t_leading_comment (c number);' || chr(10));

    l_stmts := rest_compile.split_into_statements(l_script);

    ut.expect(l_stmts.count).to_equal(1);
    ut.expect(dbms_lob.instr(l_stmts(1).stmt_text, 'create table t_leading_comment', 1, 1)).to_be_greater_than(0);
  end;

  procedure runs_nested_anonymous_block is
    l_script  clob;
    l_result  json_object_t;
  begin
    l_script :=
      to_clob('declare' || chr(10) ||
              '  l_outer number := 0;' || chr(10) ||
              'begin' || chr(10) ||
              '  declare' || chr(10) ||
              '    l_inner number := 1;' || chr(10) ||
              '  begin' || chr(10) ||
              '    l_outer := l_outer + l_inner;' || chr(10) ||
              '  exception' || chr(10) ||
              '    when others then' || chr(10) ||
              '      raise;' || chr(10) ||
              '  end;' || chr(10) ||
              '  if l_outer != 1 then' || chr(10) ||
              '    raise_application_error(-20001, ''unexpected value'');' || chr(10) ||
              '  end if;' || chr(10) ||
              'exception' || chr(10) ||
              '  when others then' || chr(10) ||
              '    raise;' || chr(10) ||
              'end;' || chr(10) ||
              '/' || chr(10));

    l_result := rest_compile.run_content(p_fname => 'nested_block_test.sql',
                                         p_script_content => l_script);

    ut.expect(l_result.get_number('total_statements')).to_equal(1);
    ut.expect(l_result.get_number('executed_count')).to_equal(1);
  end;

  procedure runs_anonymous_block_with_multiline_comment is
    l_script  clob;
    l_result  json_object_t;
  begin
    l_script :=
      to_clob('declare' || chr(10) ||
              '  l_value number := 1;' || chr(10) ||
              'begin' || chr(10) ||
              '  /*' || chr(10) ||
              '    ------- TEMPLATE END -------' || chr(10) ||
              '    keep this text inside the comment block' || chr(10) ||
              '  */' || chr(10) ||
              '  l_value := l_value + 1;' || chr(10) ||
              '  if l_value != 2 then' || chr(10) ||
              '    raise_application_error(-20002, ''unexpected value'');' || chr(10) ||
              '  end if;' || chr(10) ||
              'exception' || chr(10) ||
              '  when others then' || chr(10) ||
              '    raise;' || chr(10) ||
              'end;' || chr(10) ||
              '/' || chr(10));

    l_result := rest_compile.run_content(p_fname => 'comment_block_test.sql',
                                         p_script_content => l_script);

    ut.expect(l_result.get_number('total_statements')).to_equal(1);
    ut.expect(l_result.get_number('executed_count')).to_equal(1);
  end;

  procedure runs_simple_ddl_with_trailing_semicolons is
    l_script clob;
    l_result json_object_t;
  begin
    l_script :=
      to_clob('begin' || chr(10) ||
              '  execute immediate ''drop table rc_semicolon_ddl_t purge'';' || chr(10) ||
              'exception' || chr(10) ||
              '  when others then' || chr(10) ||
              '    if sqlcode != -942 then' || chr(10) ||
              '      raise;' || chr(10) ||
              '    end if;' || chr(10) ||
              'end;' || chr(10) ||
              '/' || chr(10) ||
              'create table rc_semicolon_ddl_t (' || chr(10) ||
              '  id number not null' || chr(10) ||
              ');' || chr(10) ||
              'create unique index rc_semicolon_ddl_i1 on rc_semicolon_ddl_t' || chr(10) ||
              '  (id)' || chr(10) ||
              '  logging' || chr(10) ||
              ';' || chr(10) ||
              'drop table rc_semicolon_ddl_t purge;' || chr(10));

    l_result := rest_compile.run_content(p_fname => 'simple_ddl_semicolon_test.sql',
                                         p_script_content => l_script);

    ut.expect(l_result.get_number('total_statements')).to_equal(4);
    ut.expect(l_result.get_number('executed_count')).to_equal(4);
  end;

  procedure runs_simple_ddl_with_slash_terminator is
    l_script clob;
    l_result json_object_t;
  begin
    l_script :=
      to_clob('begin' || chr(10) ||
              '  execute immediate ''drop table rc_slash_ddl_t purge'';' || chr(10) ||
              'exception' || chr(10) ||
              '  when others then' || chr(10) ||
              '    if sqlcode != -942 then' || chr(10) ||
              '      raise;' || chr(10) ||
              '    end if;' || chr(10) ||
              'end;' || chr(10) ||
              '/' || chr(10) ||
              'create table rc_slash_ddl_t (' || chr(10) ||
              '  id number not null' || chr(10) ||
              ');' || chr(10) ||
              'create unique index rc_slash_ddl_i1 on rc_slash_ddl_t' || chr(10) ||
              '  (id)' || chr(10) ||
              '/' || chr(10) ||
              'drop table rc_slash_ddl_t purge;' || chr(10));

    l_result := rest_compile.run_content(p_fname => 'simple_ddl_slash_test.sql',
                                         p_script_content => l_script);

    ut.expect(l_result.get_number('total_statements')).to_equal(4);
    ut.expect(l_result.get_number('executed_count')).to_equal(4);
  end;

  procedure runs_plain_blob_payload is
    l_payload   blob;
    l_result    json_object_t;
  begin
    l_payload := clob_to_blob_utf8(to_clob('begin null; end;' || chr(10) || '/' || chr(10)));

    l_result := rest_compile.run_payload(p_request_name => 'plain_payload_test.sql',
                                         p_payload      => l_payload,
                                         p_content_type => 'text/plain');

    ut.expect(json_value_varchar2(l_result, '$.success')).to_equal('true');
    ut.expect(json_value_varchar2(l_result, '$.file_name')).to_equal('plain_payload_test.sql');
    ut.expect(json_value_varchar2(l_result, '$.is_zip')).to_equal('false');
    ut.expect(json_value_varchar2(l_result, '$.info.total_statements')).to_equal('1');
  end;

  procedure runs_single_file_zip_payload is
    l_payload   blob;
    l_result    json_object_t;
  begin
    l_payload := create_zip_payload(p_file_name    => 'db/ati/demo_zip_payload.sql',
                                    p_file_content => to_clob('begin null; end;' || chr(10) || '/' || chr(10)));

    l_result := rest_compile.run_payload(p_request_name => 'compile_request.zip',
                                         p_payload      => l_payload,
                                         p_content_type => 'application/zip');

    ut.expect(json_value_varchar2(l_result, '$.success')).to_equal('true');
    ut.expect(json_value_varchar2(l_result, '$.file_name')).to_equal('db/ati/demo_zip_payload.sql');
    ut.expect(json_value_varchar2(l_result, '$.is_zip')).to_equal('true');
    ut.expect(json_value_varchar2(l_result, '$.info.total_statements')).to_equal('1');
  end;

  procedure rejects_multi_file_zip_payload is
    l_payload blob;
    l_result  json_object_t;
  begin
    l_payload := create_zip_payload(p_file_name           => 'db/ati/demo_zip_payload.sql',
                                    p_file_content        => to_clob('begin null; end;' || chr(10) || '/' || chr(10)),
                                    p_second_file_name    => 'db/ati/demo_zip_payload_2.sql',
                                    p_second_file_content => to_clob('begin null; end;' || chr(10) || '/' || chr(10)));

    l_result := rest_compile.run_payload(p_request_name => 'compile_request.zip',
                                         p_payload      => l_payload,
                                         p_content_type => 'application/zip');

    ut.expect(json_value_varchar2(l_result, '$.success')).to_equal('false');
    ut.expect(instr(json_value_varchar2(l_result, '$.message'), 'exactly one file')).to_be_greater_than(0);
  end;

  procedure rejects_invalid_zip_payload is
    l_payload blob;
    l_result  json_object_t;
  begin
    l_payload := clob_to_blob_utf8(to_clob('not a zip payload'));

    l_result := rest_compile.run_payload(p_request_name => 'compile_request.zip',
                                         p_payload      => l_payload,
                                         p_content_type => 'application/zip');

    ut.expect(json_value_varchar2(l_result, '$.success')).to_equal('false');
    ut.expect(json_value_varchar2(l_result, '$.message')).to_be_not_null;
  end;

  procedure compile_error_is_warning_and_next_statement_runs is
    l_script      clob;
    l_result      json_object_t;
    l_grant_count number;
    l_info        json_object_t;
    l_logs        json_array_t;
    l_warning     json_object_t;
    l_grant       json_object_t;
    l_problem     json_object_t;

    procedure drop_fixtures is
    begin
      begin
        execute immediate 'drop view rc_broken_v';
      exception
        when others then
          if sqlcode != -942 then raise; end if;
      end;
      begin
        execute immediate 'drop table rc_broken_v_t purge';
      exception
        when others then
          if sqlcode != -942 then raise; end if;
      end;
    end;
  begin
    drop_fixtures;
    execute immediate 'create table rc_broken_v_t (id number)';

    -- one file: a view with a compile error, followed by a grant
    l_script :=
      to_clob('create or replace force view rc_broken_v as' || chr(10) ||
              '  select no_such_column from rc_broken_v_t' || chr(10) ||
              '/' || chr(10) ||
              'grant select on rc_broken_v_t to public;' || chr(10));

    l_result := rest_compile.run_payload(p_request_name => 'db/ati/views/rc_broken_v.sql',
                                         p_payload      => clob_to_blob_utf8(l_script),
                                         p_content_type => 'text/plain');

    select count(*)
      into l_grant_count
      from user_tab_privs_made
     where table_name = 'RC_BROKEN_V_T'
       and grantee    = 'PUBLIC'
       and privilege  = 'SELECT';

    drop_fixtures;

    l_info    := l_result.get_object('info');
    l_logs    := l_result.get_array('log_results');
    l_warning := treat(l_logs.get(0) as json_object_t);
    l_grant   := treat(l_logs.get(1) as json_object_t);
    l_problem := treat(l_warning.get_array('user_errors').get(0) as json_object_t);

    ut.expect(json_value_varchar2(l_result, '$.success')).to_equal('true');
    ut.expect(l_info.get_number('total_statements')).to_equal(2);
    ut.expect(l_info.get_number('executed_count')).to_equal(2);
    ut.expect(l_info.get_number('warning_count')).to_equal(1);
    ut.expect(l_warning.get_string('status')).to_equal('WARNING');
    ut.expect(l_warning.get_string('error_message')).to_be_like('ORA-24344%');
    ut.expect(l_problem.get_string('attribute')).to_equal('ERROR');
    ut.expect(l_problem.get_string('fileinfo')).to_be_like('db/ati/views/rc_broken_v.sql:%');
    ut.expect(l_grant.get_string('status')).to_equal('SUCCESS');
    ut.expect(l_grant_count).to_equal(1);
  end;

  procedure splits_create_non_plsql_units_on_semicolon is
    l_script clob;
    l_stmts  rest_compile.t_statement_list;
  begin
    l_script :=
      to_clob('create or replace view rc_v1 as select 1 x from dual;' || chr(10) ||
              'create or replace editionable view rc_v2 as' || chr(10) ||
              '  select 2 x from dual;' || chr(10) ||
              'create or replace' || chr(10) ||
              '  force view rc_v3 as select 3 x from dual;' || chr(10) ||
              'create or replace synonym rc_s1 for dual;' || chr(10) ||
              'create or replace view rc_v4 (a,' || chr(10) ||
              '  b) as select 1, 2 from dual;' || chr(10) ||
              'create or' || chr(10) ||
              '  replace view rc_v5 as select 5 x from dual;' || chr(10));

    l_stmts := rest_compile.split_into_statements(l_script);

    ut.expect(l_stmts.count).to_equal(6);
    ut.expect(dbms_lob.instr(l_stmts(5).stmt_text, 'rc_v4', 1, 1)).to_be_greater_than(0);
    ut.expect(l_stmts(5).stmt_type).to_be_null();
    ut.expect(dbms_lob.instr(l_stmts(6).stmt_text, 'rc_v5', 1, 1)).to_be_greater_than(0);
    ut.expect(l_stmts(6).stmt_type).to_be_null();
    ut.expect(dbms_lob.instr(l_stmts(1).stmt_text, 'rc_v1', 1, 1)).to_be_greater_than(0);
    ut.expect(dbms_lob.instr(l_stmts(2).stmt_text, 'rc_v2', 1, 1)).to_be_greater_than(0);
    ut.expect(dbms_lob.instr(l_stmts(3).stmt_text, 'rc_v3', 1, 1)).to_be_greater_than(0);
    ut.expect(dbms_lob.instr(l_stmts(4).stmt_text, 'rc_s1', 1, 1)).to_be_greater_than(0);
  end;

  procedure create_plsql_units_still_need_slash is
    l_script clob;
    l_stmts  rest_compile.t_statement_list;
  begin
    l_script :=
      to_clob('create or replace type rc_t1 as object (x number);' || chr(10) ||
              '/' || chr(10) ||
              'create or replace editionable trigger rc_trg1' || chr(10) ||
              '  before insert on rc_x for each row' || chr(10) ||
              'begin' || chr(10) ||
              '  null;' || chr(10) ||
              'end;' || chr(10) ||
              '/' || chr(10) ||
              'create or replace noneditionable procedure rc_p1 is' || chr(10) ||
              'begin' || chr(10) ||
              '  null;' || chr(10) ||
              'end;' || chr(10) ||
              '/' || chr(10) ||
              'create or replace editionable' || chr(10) ||
              '  package rc_pkg1 is' || chr(10) ||
              '  procedure x;' || chr(10) ||
              'end;' || chr(10) ||
              '/' || chr(10));

    l_stmts := rest_compile.split_into_statements(l_script);

    ut.expect(l_stmts.count).to_equal(4);
    ut.expect(l_stmts(4).stmt_type).to_equal('PACKAGE');
    ut.expect(dbms_lob.instr(l_stmts(1).stmt_text, 'rc_t1', 1, 1)).to_be_greater_than(0);
    ut.expect(dbms_lob.instr(l_stmts(2).stmt_text, 'end;', 1, 1)).to_be_greater_than(0);
    ut.expect(dbms_lob.instr(l_stmts(3).stmt_text, 'rc_p1', 1, 1)).to_be_greater_than(0);
  end;

  procedure runs_create_view_without_slash is
    l_script     clob;
    l_result     json_object_t;
    l_info       json_object_t;
    l_view_count number;

    procedure drop_fixtures is
    begin
      for v in (select view_name from user_views where view_name in ('RC_NOSLASH_V1', 'RC_NOSLASH_V2')) loop
        execute immediate 'drop view ' || v.view_name;
      end loop;
    end;
  begin
    drop_fixtures;

    l_script :=
      to_clob('create or replace view rc_noslash_v1 as select 1 x from dual;' || chr(10) ||
              'create or replace force view rc_noslash_v2 as' || chr(10) ||
              '  select x from rc_noslash_v1;' || chr(10));

    l_result := rest_compile.run_payload(p_request_name => 'db/ati/views/rc_noslash_v.sql',
                                         p_payload      => clob_to_blob_utf8(l_script),
                                         p_content_type => 'text/plain');

    select count(*)
      into l_view_count
      from user_views
     where view_name in ('RC_NOSLASH_V1', 'RC_NOSLASH_V2');

    drop_fixtures;

    l_info := l_result.get_object('info');
    ut.expect(json_value_varchar2(l_result, '$.success')).to_equal('true');
    ut.expect(l_info.get_number('total_statements')).to_equal(2);
    ut.expect(l_info.get_number('executed_count')).to_equal(2);
    ut.expect(l_info.get_number('warning_count')).to_equal(0);
    ut.expect(l_view_count).to_equal(2);
  end;

  procedure reports_unterminated_leftover is
    l_script    clob;
    l_result    json_object_t;
    l_info      json_object_t;
    l_logs      json_array_t;
    l_leftover  json_object_t;
    l_pkg_count number;
  begin
    begin
      execute immediate 'drop package rc_leftover_p';
    exception
      when others then
        if sqlcode != -4043 then raise; end if;
    end;

    -- the package has no slash line: SQL*Plus would not run it either
    l_script :=
      to_clob('begin null; end;' || chr(10) ||
              '/' || chr(10) ||
              'create or replace package rc_leftover_p is' || chr(10) ||
              '  procedure x;' || chr(10) ||
              'end;' || chr(10));

    l_result := rest_compile.run_payload(p_request_name => 'db/ati/sources/packages/rc_leftover_p.pks',
                                         p_payload      => clob_to_blob_utf8(l_script),
                                         p_content_type => 'text/plain');

    select count(*)
      into l_pkg_count
      from user_objects
     where object_name = 'RC_LEFTOVER_P';

    l_info     := l_result.get_object('info');
    l_logs     := l_result.get_array('log_results');
    l_leftover := treat(l_logs.get(1) as json_object_t);

    ut.expect(json_value_varchar2(l_result, '$.success')).to_equal('true');
    ut.expect(l_info.get_number('total_statements')).to_equal(2);
    ut.expect(l_info.get_number('executed_count')).to_equal(1);
    ut.expect(l_info.get_number('warning_count')).to_equal(1);
    ut.expect(l_logs.get_size).to_equal(2);
    ut.expect(l_leftover.get_string('status')).to_equal('WARNING');
    ut.expect(l_leftover.get_string('error_message')).to_be_like('%not terminated%');
    ut.expect(l_leftover.get_array('statement_preview').to_clob).to_be_like('%rc_leftover_p%');
    ut.expect(l_pkg_count).to_equal(0);
  end;

  procedure view_with_plsql_declarations_needs_slash is
    l_script clob;
    l_stmts  rest_compile.t_statement_list;
  begin
    l_script :=
      to_clob('create or replace view rc_wf_v1 as' || chr(10) ||
              'with function f return number is' || chr(10) ||
              'begin' || chr(10) ||
              '  return 1;' || chr(10) ||
              'end;' || chr(10) ||
              'select f() x from dual;' || chr(10) ||
              '/' || chr(10) ||
              'create or replace view rc_wf_v2 as with procedure p is begin null; end; select 2 x from dual;' || chr(10) ||
              '/' || chr(10) ||
              'create or replace view rc_wf_v3 (x)' || chr(10) ||
              'as' || chr(10) ||
              '  with q as (select 3 x from dual) select x from q;' || chr(10));

    l_stmts := rest_compile.split_into_statements(l_script);

    ut.expect(l_stmts.count).to_equal(3);
    ut.expect(dbms_lob.instr(l_stmts(1).stmt_text, 'select f() x from dual', 1, 1)).to_be_greater_than(0);
    ut.expect(dbms_lob.instr(l_stmts(2).stmt_text, 'select 2 x from dual', 1, 1)).to_be_greater_than(0);
    ut.expect(dbms_lob.instr(l_stmts(3).stmt_text, 'rc_wf_v3', 1, 1)).to_be_greater_than(0);
    ut.expect(l_stmts(3).stmt_type).to_be_null();
  end;

  procedure runs_view_with_plsql_declarations is
    l_script     clob;
    l_result     json_object_t;
    l_info       json_object_t;
    l_view_count number;

    procedure drop_fixture is
    begin
      for v in (select view_name from user_views where view_name = 'RC_WF_RUN_V') loop
        execute immediate 'drop view ' || v.view_name;
      end loop;
    end;
  begin
    drop_fixture;

    l_script :=
      to_clob('create or replace view rc_wf_run_v as' || chr(10) ||
              'with function f return number is' || chr(10) ||
              'begin' || chr(10) ||
              '  return 1;' || chr(10) ||
              'end;' || chr(10) ||
              'select f() x from dual;' || chr(10) ||
              '/' || chr(10));

    l_result := rest_compile.run_payload(p_request_name => 'db/ati/views/rc_wf_run_v.sql',
                                         p_payload      => clob_to_blob_utf8(l_script),
                                         p_content_type => 'text/plain');

    select count(*) into l_view_count from user_views where view_name = 'RC_WF_RUN_V';
    drop_fixture;

    l_info := l_result.get_object('info');
    ut.expect(json_value_varchar2(l_result, '$.success')).to_equal('true');
    ut.expect(l_info.get_number('total_statements')).to_equal(1);
    ut.expect(l_info.get_number('executed_count')).to_equal(1);
    ut.expect(l_info.get_number('warning_count')).to_equal(0);
    ut.expect(l_view_count).to_equal(1);
  end;

  procedure create_kind_ignores_block_comments is
    l_script clob;
    l_stmts  rest_compile.t_statement_list;
  begin
    l_script :=
      to_clob('create or replace /* x */ view rc_bc_v1 as select 1 x from dual;' || chr(10) ||
              'create /* a */ or replace /* b -- c */' || chr(10) ||
              '  view rc_bc_v2 as select 2 x from dual;' || chr(10) ||
              'create or replace /* a view' || chr(10) ||
              '   in a comment */ package rc_bc_p is' || chr(10) ||
              '  procedure x;' || chr(10) ||
              'end;' || chr(10) ||
              '/' || chr(10));

    l_stmts := rest_compile.split_into_statements(l_script);

    ut.expect(l_stmts.count).to_equal(3);
    ut.expect(dbms_lob.instr(l_stmts(1).stmt_text, 'rc_bc_v1', 1, 1)).to_be_greater_than(0);
    ut.expect(l_stmts(1).stmt_type).to_be_null();
    ut.expect(dbms_lob.instr(l_stmts(2).stmt_text, 'rc_bc_v2', 1, 1)).to_be_greater_than(0);
    ut.expect(l_stmts(2).stmt_type).to_be_null();
    ut.expect(l_stmts(3).stmt_type).to_equal('PACKAGE');
  end;

  procedure package_body_keyword_on_next_line is
    l_script clob;
    l_stmts  rest_compile.t_statement_list;
  begin
    l_script :=
      to_clob('create or replace package' || chr(10) ||
              '  body rc_nl_p is' || chr(10) ||
              '  procedure x is' || chr(10) ||
              '  begin' || chr(10) ||
              '    null;' || chr(10) ||
              '  end;' || chr(10) ||
              'end;' || chr(10) ||
              '/' || chr(10) ||
              'create or replace package' || chr(10) ||
              '  rc_nl_p is' || chr(10) ||
              '  procedure x;' || chr(10) ||
              'end;' || chr(10) ||
              '/' || chr(10));

    l_stmts := rest_compile.split_into_statements(l_script);

    ut.expect(l_stmts.count).to_equal(2);
    ut.expect(l_stmts(1).stmt_type).to_equal('PACKAGE_BODY');
    ut.expect(l_stmts(2).stmt_type).to_equal('PACKAGE');
  end;

  procedure only_mle_module_needs_slash is
    l_script clob;
    l_stmts  rest_compile.t_statement_list;
  begin
    l_script :=
      to_clob('create or replace mle env rc_env1;' || chr(10) ||
              'create or replace mle module rc_mod1 language javascript as' || chr(10) ||
              'export function f() { return 1; }' || chr(10) ||
              '/' || chr(10) ||
              'create or replace mle' || chr(10) ||
              '  env rc_env2;' || chr(10));

    l_stmts := rest_compile.split_into_statements(l_script);

    ut.expect(l_stmts.count).to_equal(3);
    ut.expect(dbms_lob.instr(l_stmts(1).stmt_text, 'rc_env1', 1, 1)).to_be_greater_than(0);
    ut.expect(l_stmts(1).stmt_type).to_be_null();
    ut.expect(dbms_lob.instr(l_stmts(2).stmt_text, 'return 1;', 1, 1)).to_be_greater_than(0);
    ut.expect(l_stmts(3).stmt_type).to_be_null();
  end;

  procedure plain_create_plsql_units_need_slash is
    l_script clob;
    l_stmts  rest_compile.t_statement_list;
  begin
    l_script :=
      to_clob('create table rc_pc_t (x number);' || chr(10) ||
              'create package rc_pc_p is' || chr(10) ||
              '  procedure x;' || chr(10) ||
              'end;' || chr(10) ||
              '/' || chr(10) ||
              'create editionable type rc_pc_t1 as object (x number);' || chr(10) ||
              '/' || chr(10) ||
              'create procedure rc_pc_pr is' || chr(10) ||
              'begin' || chr(10) ||
              '  null;' || chr(10) ||
              'end;' || chr(10) ||
              '/' || chr(10) ||
              'create view rc_pc_v as select 1 x from dual;' || chr(10));

    l_stmts := rest_compile.split_into_statements(l_script);

    ut.expect(l_stmts.count).to_equal(5);
    ut.expect(l_stmts(1).stmt_type).to_be_null();
    ut.expect(l_stmts(2).stmt_type).to_equal('PACKAGE');
    ut.expect(dbms_lob.instr(l_stmts(2).stmt_text, 'end;', 1, 1)).to_be_greater_than(0);
    ut.expect(dbms_lob.instr(l_stmts(3).stmt_text, 'rc_pc_t1', 1, 1)).to_be_greater_than(0);
    ut.expect(l_stmts(4).stmt_type).to_equal('PROCEDURE');
    ut.expect(l_stmts(5).stmt_type).to_be_null();
  end;

  procedure file_end_marker_ends_included_file is
    l_script     clob;
    l_result     json_object_t;
    l_info       json_object_t;
    l_logs       json_array_t;
    l_leftover   json_object_t;
    l_next       json_object_t;
    l_t1_count   number;
    l_t2_count   number;
  begin
    for t in (select table_name from user_tables where table_name in ('RC_EOF_T1', 'RC_EOF_T2')) loop
      execute immediate 'drop table ' || t.table_name || ' purge';
    end loop;

    -- the payload apply.sh builds from master.sql including t1.sql and
    -- t2.sql: t1.sql ends without ';'
    l_script :=
      to_clob('create table rc_eof_t1 (id number)' || chr(10) ||
              rest_compile.c_file_end_marker || ' db/app/tables/rc_eof_t1.sql' || chr(10) ||
              'create table rc_eof_t2 (id number);' || chr(10) ||
              rest_compile.c_file_end_marker || ' db/app/tables/rc_eof_t2.sql' || chr(10) ||
              rest_compile.c_file_end_marker || ' db/app/master.sql' || chr(10));

    l_result := rest_compile.run_payload(p_request_name => 'db/app/master.sql',
                                         p_payload      => clob_to_blob_utf8(l_script),
                                         p_content_type => 'text/plain');

    select count(*) into l_t1_count from user_tables where table_name = 'RC_EOF_T1';
    select count(*) into l_t2_count from user_tables where table_name = 'RC_EOF_T2';

    l_info     := l_result.get_object('info');
    l_logs     := l_result.get_array('log_results');
    l_leftover := treat(l_logs.get(0) as json_object_t);
    l_next     := treat(l_logs.get(1) as json_object_t);

    ut.expect(json_value_varchar2(l_result, '$.success')).to_equal('true');
    ut.expect(l_info.get_number('total_statements')).to_equal(2);
    ut.expect(l_info.get_number('executed_count')).to_equal(1);
    ut.expect(l_info.get_number('warning_count')).to_equal(1);
    ut.expect(l_leftover.get_string('status')).to_equal('WARNING');
    ut.expect(l_leftover.get_string('statement_type')).to_equal('INCOMPLETE');
    ut.expect(l_leftover.get_string('error_message')).to_be_like('%end of db/app/tables/rc_eof_t1.sql %not terminated%');
    ut.expect(l_leftover.get_string('file_name')).to_equal('db/app/tables/rc_eof_t1.sql');
    ut.expect(l_next.has('file_name')).to_be_false();
    ut.expect(l_leftover.get_array('statement_preview').to_clob).not_to_be_like('%rc_eof_t2%');
    ut.expect(l_leftover.get_array('statement_preview').to_clob).not_to_be_like('%' || rest_compile.c_file_end_marker || '%');
    ut.expect(l_next.get_string('status')).to_equal('SUCCESS');
    ut.expect(l_t1_count).to_equal(0);
    ut.expect(l_t2_count).to_equal(1);

    execute immediate 'drop table rc_eof_t2 purge';
  end;

  procedure file_end_marker_resets_parser_state is
    l_script clob;
    l_stmts  rest_compile.t_statement_list;
  begin
    l_script :=
      to_clob('begin' || chr(10) ||
              '  null;' || chr(10) ||
              rest_compile.c_file_end_marker || ' a.sql' || chr(10) ||
              'select 1 from dual;' || chr(10) ||
              '/* open comment' || chr(10) ||
              rest_compile.c_file_end_marker || ' b.sql' || chr(10) ||
              'select 2 from dual;' || chr(10) ||
              'select ''open string' || chr(10) ||
              rest_compile.c_file_end_marker || ' c.sql' || chr(10) ||
              'create or replace package rc_eof_p is' || chr(10) ||
              '  procedure x;' || chr(10) ||
              'end;' || chr(10) ||
              '/' || chr(10) ||
              rest_compile.c_file_end_marker || ' d.sql' || chr(10));

    l_stmts := rest_compile.split_into_statements(l_script);

    ut.expect(l_stmts.count).to_equal(5);
    ut.expect(l_stmts(1).stmt_type).to_equal('INCOMPLETE');
    ut.expect(l_stmts(1).file_name).to_equal('a.sql');
    ut.expect(dbms_lob.instr(l_stmts(2).stmt_text, 'select 1 from dual', 1, 1)).to_equal(1);
    ut.expect(dbms_lob.instr(l_stmts(3).stmt_text, 'select 2 from dual', 1, 1)).to_equal(1);
    ut.expect(l_stmts(4).stmt_type).to_equal('INCOMPLETE');
    ut.expect(l_stmts(4).file_name).to_equal('c.sql');
    ut.expect(l_stmts(5).stmt_type).to_equal('PACKAGE');
    for i in 1 .. l_stmts.count loop
      ut.expect(dbms_lob.instr(l_stmts(i).stmt_text, rest_compile.c_file_end_marker, 1, 1)).to_equal(0);
    end loop;
  end;

  procedure anonymous_block_without_slash_at_end_is_incomplete is
    l_stmts rest_compile.t_statement_list;
  begin
    l_stmts := rest_compile.split_into_statements(
      to_clob('begin' || chr(10) ||
              '  null;' || chr(10) ||
              'end;' || chr(10)));

    ut.expect(l_stmts.count).to_equal(1);
    ut.expect(l_stmts(1).stmt_type).to_equal('INCOMPLETE');

    l_stmts := rest_compile.split_into_statements(
      to_clob('declare' || chr(10) ||
              '  l_n number;' || chr(10) ||
              'begin' || chr(10) ||
              '  l_n := 1;' || chr(10) ||
              'end;' || chr(10)));

    ut.expect(l_stmts.count).to_equal(1);
    ut.expect(l_stmts(1).stmt_type).to_equal('INCOMPLETE');
  end;

  procedure anonymous_block_taking_in_code_is_block_overrun is
    l_stmts rest_compile.t_statement_list;
  begin
    -- SQL*Plus: after END; the buffer stays open until the slash line, so
    -- the select is taken into the block, and the whole buffer runs at the
    -- slash line, as in SQL*Plus. rest_compile marks what it took in, for
    -- the error message.
    l_stmts := rest_compile.split_into_statements(
      to_clob('begin null; end;' || chr(10) ||
              '-- a comment' || chr(10) ||
              'select 1 from dual;' || chr(10) ||
              '/' || chr(10) ||
              'select 2 from dual;' || chr(10)));

    ut.expect(l_stmts.count).to_equal(2);
    ut.expect(l_stmts(1).stmt_type).to_equal(rest_compile.c_stmt_plsql);
    ut.expect(l_stmts(1).ended_by).to_equal('/');
    ut.expect(l_stmts(1).took_in).to_equal('select 1 from dual;');
    ut.expect(dbms_lob.instr(l_stmts(1).stmt_text, 'begin null; end;', 1, 1)).to_equal(1);
    ut.expect(dbms_lob.instr(l_stmts(1).stmt_text, 'select 1 from dual', 1, 1)).to_be_greater_than(0);
    ut.expect(dbms_lob.instr(l_stmts(2).stmt_text, 'select 2 from dual', 1, 1)).to_equal(1);
    ut.expect(l_stmts(2).took_in).to_be_null();

    -- open up to the end of the payload
    l_stmts := rest_compile.split_into_statements(
      to_clob('declare' || chr(10) ||
              '  l_n number;' || chr(10) ||
              'begin' || chr(10) ||
              '  l_n := 1;' || chr(10) ||
              'end;' || chr(10) ||
              '' || chr(10) ||
              'insert into t values (1);' || chr(10) ||
              'insert into t values (2);' || chr(10) ||
              'insert into t values (3);' || chr(10) ||
              'insert into t values (4);' || chr(10)));

    ut.expect(l_stmts.count).to_equal(1);
    ut.expect(l_stmts(1).stmt_type).to_equal(rest_compile.c_stmt_block_overrun);
    ut.expect(l_stmts(1).ended_by).to_be_null();
    ut.expect(l_stmts(1).took_in).to_equal('insert into t values (1); | insert into t values (2); | insert into t values (3);');
  end;

  procedure anonymous_block_taking_in_code_up_to_slash_fails is
    l_script clob;
    l_result json_object_t;
    l_logs   json_array_t;
    l_first  json_object_t;
    l_block  json_object_t;
    l_count  number;
  begin
    drop_rc_ab_tables;

    l_script :=
      to_clob('create table rc_ab_t1 (id number);' || chr(10) ||
              'begin' || chr(10) ||
              '  execute immediate ''create table rc_ab_t2 (id number)'';' || chr(10) ||
              'end;' || chr(10) ||
              'create table rc_ab_t3 (id number);' || chr(10) ||
              'insert into rc_ab_t1 values (1);' || chr(10) ||
              '/' || chr(10) ||
              'create table rc_ab_t4 (id number);' || chr(10));

    l_result := rest_compile.run_payload(p_request_name => 'db/app/dml/blocks.sql',
                                         p_payload      => clob_to_blob_utf8(l_script),
                                         p_content_type => 'text/plain');

    l_logs  := l_result.get_array('log_results');
    l_first := treat(l_logs.get(0) as json_object_t);
    l_block := treat(l_logs.get(1) as json_object_t);

    ut.expect(json_value_varchar2(l_result, '$.success')).to_equal('false');
    ut.expect(l_logs.get_size).to_equal(2);
    ut.expect(l_first.get_string('status')).to_equal('SUCCESS');
    ut.expect(l_block.get_string('status')).to_equal('ERROR');
    ut.expect(l_block.get_string('statement_type')).to_equal(rest_compile.c_stmt_block_overrun);
    ut.expect(l_block.get_string('error_message')).to_be_like('Anonymous block in %Lines taken in: % - ORA-06550%PLS-00103%');
    ut.expect(l_block.get_string('error_message')).to_be_like('%db/app/dml/blocks.sql%no "/" line%next "/" line%');
    ut.expect(l_block.get_string('error_message')).to_be_like('%create table rc_ab_t3 (id number); | insert into rc_ab_t1 values (1);%');
    ut.expect(l_block.get_array('statement_preview').to_clob).to_be_like('%rc_ab_t2%');
    ut.expect(json_value_varchar2(l_result, '$.message')).to_be_like('%PLS-00103%');

    select count(*) into l_count from user_tables where table_name = 'RC_AB_T1';
    ut.expect(l_count).to_equal(1);
    select count(*) into l_count from user_tables where table_name in ('RC_AB_T2', 'RC_AB_T3', 'RC_AB_T4');
    ut.expect(l_count).to_equal(0);

    drop_rc_ab_tables;
  end;

  procedure anonymous_block_taking_in_code_at_marker_fails is
    l_script clob;
    l_result json_object_t;
    l_logs   json_array_t;
    l_block  json_object_t;
    l_count  number;
  begin
    drop_rc_ab_tables;

    -- master.sql includes b.sql: its block has no '/' and is followed by
    -- an insert, so the block takes in the insert up to the end of b.sql
    l_script :=
      to_clob('begin' || chr(10) ||
              '  execute immediate ''create table rc_ab_t1 (id number)'';' || chr(10) ||
              'end;' || chr(10) ||
              '-- then fill it' || chr(10) ||
              'insert into rc_ab_t1 values (1);' || chr(10) ||
              rest_compile.c_file_end_marker || ' db/app/dml/b.sql' || chr(10) ||
              'create table rc_ab_t2 (id number);' || chr(10) ||
              rest_compile.c_file_end_marker || ' db/app/master.sql' || chr(10));

    l_result := rest_compile.run_payload(p_request_name => 'db/app/master.sql',
                                         p_payload      => clob_to_blob_utf8(l_script),
                                         p_content_type => 'text/plain');

    l_logs  := l_result.get_array('log_results');
    l_block := treat(l_logs.get(0) as json_object_t);

    ut.expect(json_value_varchar2(l_result, '$.success')).to_equal('false');
    ut.expect(l_logs.get_size).to_equal(1);
    ut.expect(l_block.get_string('status')).to_equal('ERROR');
    ut.expect(l_block.get_string('statement_type')).to_equal(rest_compile.c_stmt_block_overrun);
    ut.expect(l_block.get_string('file_name')).to_equal('db/app/dml/b.sql');
    ut.expect(l_block.get_string('error_message')).to_be_like('%db/app/dml/b.sql%no "/" line%end of the file%');
    ut.expect(l_block.get_string('error_message')).to_be_like('%insert into rc_ab_t1 values (1);%');
    ut.expect(l_block.get_string('error_message')).not_to_be_like('%then fill it%');
    ut.expect(l_block.get_array('statement_preview').to_clob).to_be_like('%rc_ab_t1 (id number)%');

    select count(*) into l_count from user_tables where table_name in ('RC_AB_T1', 'RC_AB_T2');
    ut.expect(l_count).to_equal(0);

    drop_rc_ab_tables;
  end;

  procedure create_after_unslashed_block_does_not_end_it is
    l_stmts rest_compile.t_statement_list;
  begin
    l_stmts := rest_compile.split_into_statements(
      to_clob('begin' || chr(10) ||
              '  null;' || chr(10) ||
              'end;' || chr(10) ||
              'create table rc_ab_t1 (id number);' || chr(10) ||
              'select 1 from dual;' || chr(10) ||
              '/' || chr(10) ||
              'begin null; end;' || chr(10) ||
              'create or replace view rc_ab_v1 as select 1 x from dual;' || chr(10) ||
              'select 2 from dual;' || chr(10)));

    ut.expect(l_stmts.count).to_equal(2);
    ut.expect(l_stmts(1).stmt_type).to_equal(rest_compile.c_stmt_plsql);
    ut.expect(l_stmts(1).took_in).to_equal('create table rc_ab_t1 (id number); | select 1 from dual;');
    ut.expect(l_stmts(2).stmt_type).to_equal(rest_compile.c_stmt_block_overrun);
    ut.expect(l_stmts(2).took_in).to_equal('create or replace view rc_ab_v1 as select 1 x from dual; | select 2 from dual;');
  end;

  procedure labeled_block_needs_slash is
    l_stmts rest_compile.t_statement_list;
  begin
    -- label on its own line before BEGIN
    l_stmts := rest_compile.split_into_statements(
      to_clob('<<outer>>' || chr(10) ||
              'begin' || chr(10) ||
              '  null;' || chr(10) ||
              'end outer;' || chr(10)));

    ut.expect(l_stmts.count).to_equal(1);
    ut.expect(l_stmts(1).stmt_type).to_equal(rest_compile.c_stmt_incomplete);

    -- label and DECLARE on one line, a nested labeled block, with slash line
    l_stmts := rest_compile.split_into_statements(
      to_clob('<<outer>> declare' || chr(10) ||
              '  l_n number;' || chr(10) ||
              'begin' || chr(10) ||
              '  <<inner>> begin' || chr(10) ||
              '    l_n := 1;' || chr(10) ||
              '  end inner;' || chr(10) ||
              'end outer;' || chr(10) ||
              '/' || chr(10) ||
              '<<l>> begin null; end;' || chr(10) ||
              'select 1 from dual;' || chr(10)));

    ut.expect(l_stmts.count).to_equal(2);
    ut.expect(l_stmts(1).stmt_type).to_equal(rest_compile.c_stmt_plsql);
    ut.expect(dbms_lob.instr(l_stmts(1).stmt_text, 'end outer;', 1, 1)).to_be_greater_than(0);
    ut.expect(l_stmts(2).stmt_type).to_equal(rest_compile.c_stmt_block_overrun);
    ut.expect(l_stmts(2).took_in).to_equal('select 1 from dual;');
  end;

  procedure local_subprogram_headers_do_not_close_block is
    l_script clob;
    l_stmts  rest_compile.t_statement_list;
  begin
    l_script :=
      to_clob('declare' || chr(10) ||
              '  procedure p(' || chr(10) ||
              '    p_x in number' || chr(10) ||
              '  )' || chr(10) ||
              '  is' || chr(10) ||
              '  begin' || chr(10) ||
              '    null;' || chr(10) ||
              '  end p;' || chr(10) ||
              '  function f' || chr(10) ||
              '    return number' || chr(10) ||
              '  as' || chr(10) ||
              '  begin' || chr(10) ||
              '    return 1;' || chr(10) ||
              '  end f;' || chr(10) ||
              '  procedure q;' || chr(10) ||
              '  function g(p_n in number) return number;' || chr(10) ||
              '  procedure q' || chr(10) ||
              '  is' || chr(10) ||
              '    function inner return number' || chr(10) ||
              '    is' || chr(10) ||
              '    begin' || chr(10) ||
              '      return 2;' || chr(10) ||
              '    end inner;' || chr(10) ||
              '  begin' || chr(10) ||
              '    null;' || chr(10) ||
              '  end q;' || chr(10) ||
              '  function g(p_n in number) return number is begin return p_n; end g;' || chr(10) ||
              'begin' || chr(10) ||
              '  p(1);' || chr(10) ||
              '  q;' || chr(10) ||
              'end;' || chr(10));

    -- with the slash line: one block, nothing taken in
    l_stmts := rest_compile.split_into_statements(l_script || '/' || chr(10));
    ut.expect(l_stmts.count).to_equal(1);
    ut.expect(l_stmts(1).stmt_type).to_equal(rest_compile.c_stmt_plsql);
    ut.expect(l_stmts(1).took_in).to_be_null();

    -- without it: a lone block at the end of the file, INCOMPLETE
    l_stmts := rest_compile.split_into_statements(l_script);
    ut.expect(l_stmts.count).to_equal(1);
    ut.expect(l_stmts(1).stmt_type).to_equal(rest_compile.c_stmt_incomplete);
  end;

  procedure block_miscounted_but_slashed_runs is
    l_result json_object_t;
    l_info   json_object_t;
    l_logs   json_array_t;
    l_entry  json_object_t;
    l_count  number;
  begin
    drop_rc_ab_tables;
    execute immediate 'create table rc_ab_t1 (id number)';

    -- the quoted identifier "end" makes the heuristic see the block's end
    -- too early; the block is valid and has its slash line, so it runs
    l_result := rest_compile.run_payload(
      p_request_name => 'db/app/dml/miscount.sql',
      p_payload      => clob_to_blob_utf8(to_clob(
                          'begin' || chr(10) ||
                          '  for r in (select 1 "end" from dual) loop null; end loop;' || chr(10) ||
                          '  insert into rc_ab_t1 values (1);' || chr(10) ||
                          'end;' || chr(10) ||
                          '/' || chr(10))),
      p_content_type => 'text/plain');

    l_info  := l_result.get_object('info');
    l_logs  := l_result.get_array('log_results');
    l_entry := treat(l_logs.get(0) as json_object_t);

    ut.expect(json_value_varchar2(l_result, '$.success')).to_equal('true');
    ut.expect(l_info.get_number('executed_count')).to_equal(1);
    ut.expect(l_info.get_number('warning_count')).to_equal(0);
    ut.expect(l_entry.get_string('status')).to_equal('SUCCESS');
    ut.expect(l_entry.get_string('statement_type')).to_equal(rest_compile.c_stmt_plsql);

    execute immediate 'select count(*) from rc_ab_t1' into l_count;
    ut.expect(l_count).to_equal(1);

    drop_rc_ab_tables;
  end;

  procedure case_expression_does_not_close_block is
    l_stmts rest_compile.t_statement_list;
  begin
    -- the END of a CASE expression is no block end: the lines after it are
    -- part of the block, not code taken in after its END;
    l_stmts := rest_compile.split_into_statements(
      to_clob('declare' || chr(10) ||
              '  l_n number;' || chr(10) ||
              'begin' || chr(10) ||
              '  l_n := case when 1 = 1 then 1 else 2 end;' || chr(10) ||
              '  case l_n' || chr(10) ||
              '    when 1 then begin null; end;' || chr(10) ||
              '    else l_n := case l_n when 2 then 3 end;' || chr(10) ||
              '  end case;' || chr(10) ||
              '  l_n := l_n + 1;' || chr(10) ||
              'end;' || chr(10) ||
              '/' || chr(10) ||
              'select case when 1 = 1 then 1 end x from dual;' || chr(10)));

    ut.expect(l_stmts.count).to_equal(2);
    ut.expect(l_stmts(1).stmt_type).to_equal(rest_compile.c_stmt_plsql);
    ut.expect(dbms_lob.instr(l_stmts(1).stmt_text, 'l_n := l_n + 1;', 1, 1)).to_be_greater_than(0);
    ut.expect(l_stmts(2).stmt_type).to_be_null();

    -- a nested BEGIN or DECLARE that is not at the start of its line
    l_stmts := rest_compile.split_into_statements(
      to_clob('begin' || chr(10) ||
              '  if 1 = 1 then begin null; end; end if;' || chr(10) ||
              '  for i in 1 .. 2 loop declare l_x number; begin l_x := i; end; end loop;' || chr(10) ||
              '  null;' || chr(10) ||
              'end;' || chr(10) ||
              '/' || chr(10)));

    ut.expect(l_stmts.count).to_equal(1);
    ut.expect(l_stmts(1).stmt_type).to_equal(rest_compile.c_stmt_plsql);
    ut.expect(dbms_lob.instr(l_stmts(1).stmt_text, 'null;' || chr(10) || 'end;', 1, 1)).to_be_greater_than(0);
  end;

  procedure case_after_end_of_case_expression_is_tracked is
    l_stmts rest_compile.t_statement_list;

    -- p_body as the body of a block without a slash line at the end of
    -- the payload, with a statement after it in the block
    function split_block(p_body in varchar2) return rest_compile.t_statement_list is
    begin
      return rest_compile.split_into_statements(
        to_clob('declare' || chr(10) ||
                '  v1 number;' || chr(10) ||
                '  v2 number;' || chr(10) ||
                'begin' || chr(10) ||
                p_body || chr(10) ||
                '  v1 := v1 + 1;' || chr(10) ||
                'end;' || chr(10)));
    end;
  begin
    -- the block is left open at the end of the payload, nothing taken in
    l_stmts := split_block('  select case when 1 = 1 then 1 end, case when 1 = 1 then 2 end into v1, v2 from dual;');
    ut.expect(l_stmts.count).to_equal(1);
    ut.expect(l_stmts(1).stmt_type).to_equal(rest_compile.c_stmt_incomplete);

    l_stmts := split_block('  select case when 1 = 1 then 1 end,' || chr(10) ||
                           '         case when 1 = 1 then 2 end into v1, v2 from dual;');
    ut.expect(l_stmts.count).to_equal(1);
    ut.expect(l_stmts(1).stmt_type).to_equal(rest_compile.c_stmt_incomplete);

    l_stmts := split_block('  v1 := case when 1 = 1 then 1 end || case when 1 = 1 then 2 end;');
    ut.expect(l_stmts.count).to_equal(1);
    ut.expect(l_stmts(1).stmt_type).to_equal(rest_compile.c_stmt_incomplete);

    l_stmts := split_block('  v1 := nvl(max(case when 1 = 1 then 1 end), 0) + case when 1 = 1 then 2 end;');
    ut.expect(l_stmts.count).to_equal(1);
    ut.expect(l_stmts(1).stmt_type).to_equal(rest_compile.c_stmt_incomplete);

    -- END CASE across a line break is still END CASE
    l_stmts := split_block('  case v1' || chr(10) ||
                           '    when 1 then null;' || chr(10) ||
                           '    else null;' || chr(10) ||
                           '  end' || chr(10) ||
                           '  case;');
    ut.expect(l_stmts.count).to_equal(1);
    ut.expect(l_stmts(1).stmt_type).to_equal(rest_compile.c_stmt_incomplete);
  end;

  procedure begin_identifier_in_sql_opens_no_block is
    l_stmts  rest_compile.t_statement_list;
    l_result json_object_t;
    l_info   json_object_t;
    l_count  number;

    -- p_sql followed by another statement splits into both, none left open
    procedure expect_two_statements(p_sql in varchar2) is
    begin
      l_stmts := rest_compile.split_into_statements(
        to_clob(p_sql || chr(10) || 'select 2 from dual;' || chr(10)));
      ut.expect(l_stmts.count, p_sql).to_equal(2);
      if l_stmts.count = 2 then
        ut.expect(nvl(l_stmts(1).stmt_type, '-'), p_sql).not_to_equal(rest_compile.c_stmt_incomplete);
        ut.expect(nvl(l_stmts(1).stmt_type, '-'), p_sql).not_to_equal(rest_compile.c_stmt_block_overrun);
        ut.expect(nvl(l_stmts(1).stmt_type, '-'), p_sql).not_to_equal(rest_compile.c_stmt_plsql);
        ut.expect(dbms_lob.instr(l_stmts(2).stmt_text, 'select 2 from dual', 1, 1), p_sql).to_equal(1);
      end if;
    end;
  begin
    expect_two_statements('insert into t (id, begin) values (1, sysdate);');
    expect_two_statements('comment on column t.begin is ''start'';');
    expect_two_statements('create table t (id number, begin date);');
    expect_two_statements('select 1 "Begin" from dual;');

    -- a quoted identifier BEGIN inside a block opens no nested block either:
    -- the block's END; closes it, so the line after it is taken in
    l_stmts := rest_compile.split_into_statements(
      to_clob('declare' || chr(10) ||
              '  l_n number;' || chr(10) ||
              'begin' || chr(10) ||
              '  select 1 "Begin" into l_n from dual;' || chr(10) ||
              'end;' || chr(10) ||
              'select 2 from dual;' || chr(10)));
    ut.expect(l_stmts.count).to_equal(1);
    ut.expect(l_stmts(1).stmt_type).to_equal(rest_compile.c_stmt_block_overrun);

    -- and they all run
    drop_rc_ab_tables;

    l_result := rest_compile.run_payload(
      p_request_name => 'db/app/tables/rc_ab_t1.sql',
      p_payload      => clob_to_blob_utf8(to_clob(
                          'create table rc_ab_t1 (id number, begin date);' || chr(10) ||
                          'insert into rc_ab_t1 (id, begin) values (1, sysdate);' || chr(10) ||
                          'comment on column rc_ab_t1.begin is ''start'';' || chr(10) ||
                          'select 1 "Begin" from dual;' || chr(10) ||
                          'create table rc_ab_t2 (id number);' || chr(10))),
      p_content_type => 'text/plain');

    l_info := l_result.get_object('info');

    ut.expect(json_value_varchar2(l_result, '$.success')).to_equal('true');
    ut.expect(l_info.get_number('executed_count')).to_equal(5);
    ut.expect(l_info.get_number('warning_count')).to_equal(0);

    select count(*) into l_count from user_tables where table_name in ('RC_AB_T1', 'RC_AB_T2');
    ut.expect(l_count).to_equal(2);

    drop_rc_ab_tables;
  end;

  procedure period_line_ends_buffer_without_running is
    l_stmts  rest_compile.t_statement_list;
    l_result json_object_t;
    l_info   json_object_t;
    l_logs   json_array_t;
    l_block  json_object_t;
    l_count  number;
  begin
    l_stmts := rest_compile.split_into_statements(
      to_clob('select 1 from dual' || chr(10) ||
              '.' || chr(10) ||
              'begin' || chr(10) ||
              '  null;' || chr(10) ||
              'end;' || chr(10) ||
              ' . ' || chr(10) ||
              'begin null; end;' || chr(10) ||
              'select 2 from dual;' || chr(10) ||
              '.' || chr(10) ||
              'select ''' || chr(10) ||
              '.' || chr(10) ||
              ''' from dual;' || chr(10)));

    ut.expect(l_stmts.count).to_equal(4);
    ut.expect(l_stmts(1).stmt_type).to_equal(rest_compile.c_stmt_incomplete);
    ut.expect(l_stmts(1).ended_by).to_equal('.');
    ut.expect(l_stmts(2).stmt_type).to_equal(rest_compile.c_stmt_incomplete);
    ut.expect(l_stmts(2).ended_by).to_equal('.');
    ut.expect(l_stmts(3).stmt_type).to_equal(rest_compile.c_stmt_block_overrun);
    ut.expect(l_stmts(3).ended_by).to_equal('.');
    -- a '.' line inside a string is part of the string
    ut.expect(l_stmts(4).stmt_type).to_be_null();

    drop_rc_ab_tables;

    l_result := rest_compile.run_payload(
      p_request_name => 'db/app/dml/period.sql',
      p_payload      => clob_to_blob_utf8(to_clob(
                          'begin' || chr(10) ||
                          '  execute immediate ''create table rc_ab_t1 (id number)'';' || chr(10) ||
                          'end;' || chr(10) ||
                          '.' || chr(10) ||
                          'create table rc_ab_t2 (id number);' || chr(10))),
      p_content_type => 'text/plain');

    l_info  := l_result.get_object('info');
    l_logs  := l_result.get_array('log_results');
    l_block := treat(l_logs.get(0) as json_object_t);

    ut.expect(json_value_varchar2(l_result, '$.success')).to_equal('true');
    ut.expect(l_info.get_number('executed_count')).to_equal(1);
    ut.expect(l_info.get_number('warning_count')).to_equal(1);
    ut.expect(l_block.get_string('status')).to_equal('WARNING');
    ut.expect(l_block.get_string('statement_type')).to_equal(rest_compile.c_stmt_incomplete);
    ut.expect(l_block.get_string('error_message')).to_be_like('%db/app/dml/period.sql%ended by a "." line%not run%');

    select count(*) into l_count from user_tables where table_name = 'RC_AB_T1';
    ut.expect(l_count).to_equal(0);
    select count(*) into l_count from user_tables where table_name = 'RC_AB_T2';
    ut.expect(l_count).to_equal(1);

    drop_rc_ab_tables;
  end;

  procedure anonymous_block_without_slash_at_marker_is_warning is
    l_script   clob;
    l_result   json_object_t;
    l_info     json_object_t;
    l_logs     json_array_t;
    l_begin    json_object_t;
    l_declare  json_object_t;
    l_next     json_object_t;
    l_count    number;
  begin
    drop_rc_ab_tables;

    -- master.sql includes b.sql and d.sql: both blocks end without '/'
    l_script :=
      to_clob('begin' || chr(10) ||
              '  execute immediate ''create table rc_ab_t1 (id number)'';' || chr(10) ||
              'end;' || chr(10) ||
              '' || chr(10) ||
              '-- only comments after the block' || chr(10) ||
              '/* still no code */' || chr(10) ||
              rest_compile.c_file_end_marker || ' db/app/dml/b.sql' || chr(10) ||
              'declare' || chr(10) ||
              '  l_ddl varchar2(100) := ''create table rc_ab_t2 (id number)'';' || chr(10) ||
              'begin' || chr(10) ||
              '  execute immediate l_ddl;' || chr(10) ||
              'end;' || chr(10) ||
              rest_compile.c_file_end_marker || ' db/app/dml/d.sql' || chr(10) ||
              'create table rc_ab_t3 (id number);' || chr(10) ||
              rest_compile.c_file_end_marker || ' db/app/master.sql' || chr(10));

    l_result := rest_compile.run_payload(p_request_name => 'db/app/master.sql',
                                         p_payload      => clob_to_blob_utf8(l_script),
                                         p_content_type => 'text/plain');

    l_info    := l_result.get_object('info');
    l_logs    := l_result.get_array('log_results');
    l_begin   := treat(l_logs.get(0) as json_object_t);
    l_declare := treat(l_logs.get(1) as json_object_t);
    l_next    := treat(l_logs.get(2) as json_object_t);

    ut.expect(json_value_varchar2(l_result, '$.success')).to_equal('true');
    ut.expect(l_info.get_number('total_statements')).to_equal(3);
    ut.expect(l_info.get_number('executed_count')).to_equal(1);
    ut.expect(l_info.get_number('warning_count')).to_equal(2);
    ut.expect(l_begin.get_string('status')).to_equal('WARNING');
    ut.expect(l_begin.get_string('statement_type')).to_equal('INCOMPLETE');
    ut.expect(l_begin.get_string('file_name')).to_equal('db/app/dml/b.sql');
    ut.expect(l_begin.get_string('error_message')).to_be_like('%end of db/app/dml/b.sql %not terminated%');
    ut.expect(l_declare.get_string('status')).to_equal('WARNING');
    ut.expect(l_declare.get_string('statement_type')).to_equal('INCOMPLETE');
    ut.expect(l_declare.get_string('file_name')).to_equal('db/app/dml/d.sql');
    ut.expect(l_next.get_string('status')).to_equal('SUCCESS');

    select count(*) into l_count from user_tables where table_name in ('RC_AB_T1', 'RC_AB_T2');
    ut.expect(l_count).to_equal(0);
    select count(*) into l_count from user_tables where table_name = 'RC_AB_T3';
    ut.expect(l_count).to_equal(1);

    drop_rc_ab_tables;
  end;

  procedure anonymous_block_with_slash_runs is
    l_script clob;
    l_result json_object_t;
    l_info   json_object_t;
    l_count  number;
  begin
    drop_rc_ab_tables;

    l_script :=
      to_clob('begin' || chr(10) ||
              '  execute immediate ''create table rc_ab_t1 (id number)'';' || chr(10) ||
              'end;' || chr(10) ||
              '/' || chr(10) ||
              'declare' || chr(10) ||
              '  l_ddl varchar2(100) := ''create table rc_ab_t2 (id number)'';' || chr(10) ||
              'begin' || chr(10) ||
              '  execute immediate l_ddl;' || chr(10) ||
              'end;' || chr(10) ||
              '/' || chr(10) ||
              'create table rc_ab_t3 (id number);' || chr(10));

    l_result := rest_compile.run_payload(p_request_name => 'db/app/dml/blocks.sql',
                                         p_payload      => clob_to_blob_utf8(l_script),
                                         p_content_type => 'text/plain');

    l_info := l_result.get_object('info');

    ut.expect(json_value_varchar2(l_result, '$.success')).to_equal('true');
    ut.expect(l_info.get_number('total_statements')).to_equal(3);
    ut.expect(l_info.get_number('executed_count')).to_equal(3);
    ut.expect(l_info.get_number('warning_count')).to_equal(0);

    select count(*) into l_count from user_tables where table_name in ('RC_AB_T1', 'RC_AB_T2', 'RC_AB_T3');
    ut.expect(l_count).to_equal(3);

    drop_rc_ab_tables;
  end;

    ------ impapp target (#131)

  -- an application id no workspace uses, and a payload that leaves a trace
  -- (table rc_impapp_marker) if anything of it were run
  function unused_app_id return number is
  begin
    return 987131;
  end;

  function impapp_marker_payload return clob is
  begin
    return to_clob('create table rc_impapp_marker (x number);' || chr(10));
  end;

  function own_workspace return varchar2 is
    l_workspace apex_workspace_schemas.workspace_name%type;
  begin
    select workspace_name
      into l_workspace
      from apex_workspace_schemas
     where schema = user
       and rownum = 1;
    return l_workspace;
  end;

  procedure expect_nothing_imported is
    l_count  number;
    l_app_id number := unused_app_id;
  begin
    select count(*) into l_count from user_tables where table_name = 'RC_IMPAPP_MARKER';
    ut.expect(l_count, 'payload was run').to_equal(0);
    select count(*) into l_count from apex_applications where application_id = l_app_id;
    ut.expect(l_count, 'application was installed').to_equal(0);
  end;

  procedure impapp_rejects_other_workspace is
    l_result json_object_t;
  begin
    l_result := rest_compile.import_app(p_app_file_content => impapp_marker_payload,
                                        p_to_workspace     => 'NO_SUCH_WORKSPACE_131',
                                        p_to_schema        => null,
                                        p_application_id   => unused_app_id);

    ut.expect(json_value_varchar2(l_result, '$.success')).to_equal('false');
    ut.expect(json_value_varchar2(l_result, '$.status')).to_equal('400');
    ut.expect(json_value_varchar2(l_result, '$.error')).to_equal('Bad Request');
    ut.expect(json_value_varchar2(l_result, '$.message')).to_be_like('%NO_SUCH_WORKSPACE_131%');
    ut.expect(json_value_varchar2(l_result, '$.message')).to_be_like('%' || own_workspace || '%');
    expect_nothing_imported;
  end;

  procedure impapp_rejects_other_schema is
    l_result json_object_t;
  begin
    l_result := rest_compile.import_app(p_app_file_content => impapp_marker_payload,
                                        p_to_workspace     => null,
                                        p_to_schema        => 'NO_SUCH_SCHEMA_131',
                                        p_application_id   => unused_app_id);

    ut.expect(json_value_varchar2(l_result, '$.success')).to_equal('false');
    ut.expect(json_value_varchar2(l_result, '$.status')).to_equal('400');
    ut.expect(json_value_varchar2(l_result, '$.message')).to_be_like('%NO_SUCH_SCHEMA_131%');
    ut.expect(json_value_varchar2(l_result, '$.message')).to_be_like('%' || user || '%');
    expect_nothing_imported;
  end;

  -- The target is resolved before anything is installed. Installing a real
  -- application needs an export file: neither this suite nor
  -- test_endpoints.sh does that.
  procedure impapp_without_target_uses_own_workspace_and_schema is
    l_target json_object_t;
  begin
    l_target := rest_compile.import_target(p_to_workspace => null,
                                           p_to_schema    => null);

    ut.expect(json_value_varchar2(l_target, '$.status')).to_be_null;
    ut.expect(json_value_varchar2(l_target, '$.workspace')).to_equal(own_workspace);
    ut.expect(json_value_varchar2(l_target, '$.schema')).to_equal(user);
  end;

  procedure impapp_with_matching_target_uses_own_workspace_and_schema is
    l_target json_object_t;
  begin
    l_target := rest_compile.import_target(p_to_workspace => lower(own_workspace),
                                           p_to_schema    => lower(user));

    ut.expect(json_value_varchar2(l_target, '$.status')).to_be_null;
    ut.expect(json_value_varchar2(l_target, '$.workspace')).to_equal(own_workspace);
    ut.expect(json_value_varchar2(l_target, '$.schema')).to_equal(user);
  end;

  ---- OAuth module binding (#133)

  procedure oauth_privilege_protects_deploy_module is
    l_privs   number;
    l_modules number;
  begin
    select count(*)
      into l_privs
      from user_ords_privileges
     where name = 'DBFLOW_REST_COMPILE_API_PRIV';

    if l_privs = 0 then
      -- token-only install (install_no_oauth.sql): nothing to check
      return;
    end if;

    select count(*)
      into l_modules
      from user_ords_privilege_modules
     where privilege_name = 'DBFLOW_REST_COMPILE_API_PRIV'
       and module_name    = 'com.dbflow.deploy';

    ut.expect(l_modules, 'com.dbflow.deploy bound to DBFLOW_REST_COMPILE_API_PRIV').to_equal(1);
  end;

  ---- statement_preview redaction (#133)

  -- the statement_preview of an unterminated statement: run_payload does not
  -- run it, it only logs it as a WARNING with its preview
  function preview_of(p_script in varchar2) return clob is
    l_result json_object_t;
    l_entry  json_object_t;
  begin
    l_result := rest_compile.run_payload(p_request_name => 'db/ati/sources/rc_redact.sql',
                                         p_payload      => clob_to_blob_utf8(to_clob(p_script)),
                                         p_content_type => 'text/plain');
    l_entry  := treat(l_result.get_array('log_results').get(0) as json_object_t);
    ut.expect(l_entry.get_string('status')).to_equal('WARNING');
    return l_entry.get_array('statement_preview').to_clob;
  end preview_of;

  procedure preview_redacts_identified_by_quoted is
    l_preview clob;
  begin
    l_preview := preview_of('create user rc_redact_u IDENTIFIED BY "Secret1"');

    ut.expect(l_preview).not_to_be_like('%Secret1%');
    ut.expect(l_preview).to_equal(to_clob('["create user rc_redact_u IDENTIFIED BY ***"]'));
  end;

  procedure preview_redacts_identified_by_unquoted is
    l_preview clob;
  begin
    l_preview := preview_of('alter user rc_redact_u identified' || chr(10) ||
                            '  by Secret2 account unlock');

    ut.expect(l_preview).not_to_be_like('%Secret2%');
    ut.expect(l_preview).to_equal(to_clob('["alter user rc_redact_u identified","by *** account unlock"]'));
  end;

  procedure preview_redacts_named_argument is
    l_preview clob;
  begin
    l_preview := preview_of('begin' || chr(10) ||
                            '  rc_pkg.connect(p_user => ''u'', p_password => ''x1'', p_pwd=>Secret3,' || chr(10) ||
                            '                 p_client_secret => "s3cr3t", p_TOKEN => ''t0k'');');

    ut.expect(l_preview).not_to_be_like('%x1%');
    ut.expect(l_preview).not_to_be_like('%Secret3%');
    ut.expect(l_preview).not_to_be_like('%s3cr3t%');
    ut.expect(l_preview).not_to_be_like('%t0k%');
    ut.expect(l_preview).to_be_like('%p_user => ''u''%');
    ut.expect(l_preview).to_be_like('%p_password => ***%');
    ut.expect(l_preview).to_be_like('%p_TOKEN => ***%');
  end;

  procedure preview_redacts_assignment is
    l_preview clob;
  begin
    l_preview := preview_of('select ''token=abc'' a, ''PWD = "Geheim"'' b' || chr(10) ||
                            '  from dual where secret=x9q');

    ut.expect(l_preview).not_to_be_like('%abc%');
    ut.expect(l_preview).not_to_be_like('%Geheim%');
    ut.expect(l_preview).not_to_be_like('%x9q%');
    ut.expect(l_preview).to_be_like('%token=***%');
    ut.expect(l_preview).to_be_like('%PWD = ***%');
  end;

  procedure preview_without_credentials_unchanged is
    l_preview clob;
  begin
    l_preview := preview_of('select token_count, pwd_hint' || chr(10) ||
                            '  from rc_redact_t where id = 1');

    ut.expect(l_preview).to_equal(to_clob('["select token_count, pwd_hint","from rc_redact_t where id = 1"]'));
  end;

  ---- compile_schema enable-warnings (#130)

  -- compile_schema and the enable-warnings value (#130). Fixture: procedure
  -- RC_WRN_P depends on table RC_WRN_T; dropping and recreating the table
  -- leaves the procedure INVALID, so compile_schema (compile_all false)
  -- compiles it. RC_WRN_P has no AUTHID clause: with ENABLE:ALL its compile
  -- reports PLW-05018.

  procedure drop_wrn_fixtures is
  begin
    begin
      execute immediate 'drop procedure rc_wrn_p';
    exception
      when others then
        if sqlcode != -4043 then raise; end if;
    end;
    begin
      execute immediate 'drop table rc_wrn_t purge';
    exception
      when others then
        if sqlcode != -942 then raise; end if;
    end;
  end;

  procedure create_invalid_wrn_procedure is
  begin
    drop_wrn_fixtures;
    execute immediate 'create table rc_wrn_t (x number)';
    execute immediate 'create or replace procedure rc_wrn_p is l_count number; begin select count(*) into l_count from rc_wrn_t; end;';
    execute immediate 'drop table rc_wrn_t purge';
    execute immediate 'create table rc_wrn_t (x number)';
  end;

  function wrn_procedure_status return varchar2 is
    l_status user_objects.status%type;
  begin
    select status into l_status from user_objects where object_name = 'RC_WRN_P' and object_type = 'PROCEDURE';
    return l_status;
  end;

  function has_rc_wrn_p_warning(p_errors in json_array_t) return boolean is
    l_finding json_object_t;
  begin
    for i in 0 .. p_errors.get_size - 1 loop
      l_finding := treat(p_errors.get(i) as json_object_t);
      if l_finding.get_string('attribute') = 'WARNING'
         and l_finding.get_string('fileinfo') like '%/rc_wrn_p.sql:%' then
        return true;
      end if;
    end loop;
    return false;
  end;

  procedure restore_warning_setting is
  begin
    if g_saved_warning_setting is not null then
      dbms_warning.set_warning_setting_string(g_saved_warning_setting, 'SESSION');
      g_saved_warning_setting := null;
    end if;
    drop_wrn_fixtures;
  end;

  procedure compile_schema_with_warnings_keeps_other_settings is
    l_result   json_object_t;
    l_ccflags  user_plsql_object_settings.plsql_ccflags%type;
    l_warnings user_plsql_object_settings.plsql_warnings%type;
  begin
    g_saved_warning_setting := dbms_warning.get_warning_setting_string;
    dbms_warning.set_warning_setting_string('DISABLE:ALL', 'SESSION');
    -- rc_wrn_p is compiled with its own PLSQL_CCFLAGS, then made invalid
    execute immediate q'[alter session set plsql_ccflags = 'rc_wrn:1']';
    begin
      create_invalid_wrn_procedure;
    exception
      when others then
        execute immediate q'[alter session set plsql_ccflags = '']';
        raise;
    end;
    execute immediate q'[alter session set plsql_ccflags = '']';

    l_result := rest_compile.compile_schema(p_compile_all      => 'false',
                                            p_db_folder        => 'db',
                                            p_enable_warnings  => 'ENABLE:ALL',
                                            p_warning_string   => 'WARNING',
                                            p_warning_excludes => null);

    select plsql_ccflags, plsql_warnings
      into l_ccflags, l_warnings
      from user_plsql_object_settings
     where name = 'RC_WRN_P' and type = 'PROCEDURE';

    ut.expect(json_value_varchar2(l_result, '$.success')).to_equal('true');
    ut.expect(wrn_procedure_status).to_equal('VALID');
    ut.expect(l_warnings).to_equal('ENABLE:ALL');
    ut.expect(l_ccflags).to_equal('rc_wrn:1');
  end;

  procedure compile_schema_applies_and_restores_warnings is
    l_result  json_object_t;
    l_before  varchar2(32767);
  begin
    g_saved_warning_setting := dbms_warning.get_warning_setting_string;
    dbms_warning.set_warning_setting_string('DISABLE:ALL', 'SESSION');
    l_before := dbms_warning.get_warning_setting_string;
    create_invalid_wrn_procedure;

    l_result := rest_compile.compile_schema(p_compile_all      => 'false',
                                            p_db_folder        => 'db',
                                            p_enable_warnings  => 'ENABLE:ALL',
                                            p_warning_string   => 'WARNING',
                                            p_warning_excludes => null);

    ut.expect(json_value_varchar2(l_result, '$.status')).to_be_null;
    ut.expect(json_value_varchar2(l_result, '$.success')).to_equal('true');
    ut.expect(wrn_procedure_status).to_equal('VALID');
    ut.expect(has_rc_wrn_p_warning(l_result.get_array('errors'))).to_be_true;
    ut.expect(dbms_warning.get_warning_setting_string).to_equal(l_before);
  end;

  procedure compile_schema_rejects_invalid_warnings_value is
    type t_values is table of varchar2(4000);
    l_values t_values := t_values(
      q'[alter session set plsql_warnings='ENABLE:ALL']',
      'ENABLE:ALL; drop table rc_wrn_t',
      'ENABLE:ALL'' drop',
      'ENABLE:ALL,',
      'ENABLE:(5050,)',
      'ENABLE:SEVERE PERFORMANCE',
      'WARN:ALL');
    l_result json_object_t;
    l_before varchar2(32767);
    l_count  number;
  begin
    g_saved_warning_setting := dbms_warning.get_warning_setting_string;
    dbms_warning.set_warning_setting_string('DISABLE:ALL', 'SESSION');
    l_before := dbms_warning.get_warning_setting_string;

    for i in 1 .. l_values.count loop
      create_invalid_wrn_procedure;

      l_result := rest_compile.compile_schema(p_compile_all      => 'false',
                                              p_db_folder        => 'db',
                                              p_enable_warnings  => l_values(i),
                                              p_warning_string   => 'WARNING',
                                              p_warning_excludes => null);

      ut.expect(json_value_varchar2(l_result, '$.status'), 'status for: ' || l_values(i)).to_equal('400');
      ut.expect(json_value_varchar2(l_result, '$.error'), 'error for: ' || l_values(i)).to_equal('Bad Request');
      ut.expect(json_value_varchar2(l_result, '$.success'), 'success for: ' || l_values(i)).to_equal('false');
      ut.expect(l_result.get_string('message'), 'message for: ' || l_values(i)).to_be_like('%ENABLE:ALL,DISABLE:(5050,6009)%');
      ut.expect(wrn_procedure_status, 'RC_WRN_P after: ' || l_values(i)).to_equal('INVALID');
      ut.expect(dbms_warning.get_warning_setting_string, 'setting after: ' || l_values(i)).to_equal(l_before);
    end loop;

    select count(*) into l_count from user_tables where table_name = 'RC_WRN_T';
    ut.expect(l_count).to_equal(1);
  end;

  procedure compile_schema_restores_warnings_on_error is
    l_result json_object_t;
    l_before varchar2(32767);
  begin
    g_saved_warning_setting := dbms_warning.get_warning_setting_string;
    dbms_warning.set_warning_setting_string('DISABLE:ALL', 'SESSION');
    l_before := dbms_warning.get_warning_setting_string;
    create_invalid_wrn_procedure;

    -- a warning-excludes value that is no number list fails (ORA-01722)
    -- while the compile result is read, with the warnings enabled
    l_result := rest_compile.compile_schema(p_compile_all      => 'false',
                                            p_db_folder        => 'db',
                                            p_enable_warnings  => 'enable:all,disable:(5050,6009)',
                                            p_warning_string   => 'WARNING',
                                            p_warning_excludes => 'not-a-number');

    ut.expect(json_value_varchar2(l_result, '$.success')).to_equal('false');
    ut.expect(dbms_warning.get_warning_setting_string).to_equal(l_before);
  end;

  -- passes the format check, but dbms_warning knows no such warning number
  procedure compile_schema_rejects_value_dbms_warning_refuses is
    l_result json_object_t;
    l_before varchar2(32767);
  begin
    g_saved_warning_setting := dbms_warning.get_warning_setting_string;
    dbms_warning.set_warning_setting_string('DISABLE:ALL', 'SESSION');
    l_before := dbms_warning.get_warning_setting_string;
    create_invalid_wrn_procedure;

    l_result := rest_compile.compile_schema(p_compile_all      => 'false',
                                            p_db_folder        => 'db',
                                            p_enable_warnings  => 'ENABLE:99999999',
                                            p_warning_string   => 'WARNING',
                                            p_warning_excludes => null);

    ut.expect(json_value_varchar2(l_result, '$.status')).to_equal('400');
    ut.expect(json_value_varchar2(l_result, '$.error')).to_equal('Bad Request');
    ut.expect(json_value_varchar2(l_result, '$.success')).to_equal('false');
    ut.expect(l_result.get_string('message')).to_be_like('%ENABLE:99999999%');
    ut.expect(wrn_procedure_status).to_equal('INVALID');
    ut.expect(dbms_warning.get_warning_setting_string).to_equal(l_before);
  end;

  procedure compile_schema_without_warnings_value_changes_nothing is
    l_result json_object_t;
    l_before varchar2(32767);
  begin
    g_saved_warning_setting := dbms_warning.get_warning_setting_string;
    dbms_warning.set_warning_setting_string('DISABLE:ALL', 'SESSION');
    l_before := dbms_warning.get_warning_setting_string;
    create_invalid_wrn_procedure;

    l_result := rest_compile.compile_schema(p_compile_all      => 'false',
                                            p_db_folder        => 'db',
                                            p_enable_warnings  => '  ',
                                            p_warning_string   => 'WARNING',
                                            p_warning_excludes => null);

    ut.expect(json_value_varchar2(l_result, '$.status')).to_be_null;
    ut.expect(json_value_varchar2(l_result, '$.success')).to_equal('true');
    ut.expect(wrn_procedure_status).to_equal('VALID');
    ut.expect(has_rc_wrn_p_warning(l_result.get_array('errors'))).to_be_false;
    ut.expect(dbms_warning.get_warning_setting_string).to_equal(l_before);
  end;

    ------

   procedure test_multiline_comment_slashs is
    l_script clob;
    l_stmts  rest_compile.t_statement_list;
  begin
    l_script :=
      to_clob('create or replace package p1 is' || chr(10) ||
              '  /**' || chr(10) ||
              '  * This is a comment' || chr(10) ||
              '  */' || chr(10) ||
              '  procedure x;' || chr(10) ||
              'end;' || chr(10) ||
              '/' || chr(10));

    l_stmts := rest_compile.split_into_statements(l_script);

    ut.expect(l_stmts.count).to_equal(1);


    ut.expect(dbms_lob.instr(l_stmts(1).stmt_text, '/*', 1, 1)).to_be_greater_than(0);
  end;

  -- ===================================================================
  -- request log (#132)
  -- ===================================================================

  -- OWA environment of an ORDS request, so that the _rest endpoints can
  -- write their response and read the remote address
  procedure init_owa is
    l_names  owa.vc_arr;
    l_values owa.vc_arr;
  begin
    l_names(1) := 'REMOTE_ADDR';    l_values(1) := c_test_ip;
    l_names(2) := 'REQUEST_METHOD'; l_values(2) := 'POST';
    owa.init_cgi_env(2, l_names, l_values);
    htp.init;
  end;

  procedure install_test_token is
    l_hash varchar2(64);
  begin
    g_saved_config := null;
    for s in (select text
                from user_source
               where name = 'REST_COMPILE_CONFIG'
                 and type = 'PACKAGE'
               order by line)
    loop
      g_saved_config := g_saved_config || s.text;
    end loop;

    select lower(rawtohex(standard_hash(c_test_token, 'SHA256')))
      into l_hash
      from dual;

    execute immediate 'create or replace package rest_compile_config is' || chr(10)
                   || '  c_client_token_hash constant varchar2(64) := ''' || l_hash || ''';' || chr(10)
                   || 'end rest_compile_config;';
    init_owa;
  end;

  procedure restore_client_token is
  begin
    if g_saved_config is not null then
      execute immediate 'create or replace ' || rtrim(g_saved_config, chr(10));
    else
      execute immediate 'drop package rest_compile_config';
    end if;
    g_saved_config := null;
  end;

  -- highest log id before a request: the request's rows have higher ids
  function last_log_id return number is
    l_id number;
  begin
    select nvl(max(rcl_id), 0) into l_id from rest_compile_logs;
    return l_id;
  end;

  -- the one row a request wrote after p_after_id; fails the test on
  -- no row or more than one
  function logged_row(p_after_id in number) return rest_compile_logs%rowtype is
    l_count number;
    l_row   rest_compile_logs%rowtype;
  begin
    select count(*) into l_count from rest_compile_logs where rcl_id > p_after_id;
    ut.expect(l_count, 'log rows written by the request').to_equal(1);

    select * into l_row from rest_compile_logs where rcl_id > p_after_id;
    return l_row;
  end;

  procedure request_log_holds_no_content is
    l_count number;
  begin
    select count(*)
      into l_count
      from user_tab_columns
     where table_name = 'REST_COMPILE_LOGS'
       and data_type in ('CLOB', 'NCLOB', 'BLOB', 'BFILE', 'LONG', 'LONG RAW');

    ut.expect(l_count).to_equal(0);
  end;

  procedure compile_logs_success_row is
    l_after_id number := last_log_id;
    l_row      rest_compile_logs%rowtype;
  begin
    rest_compile.set_request_token(c_test_token, c_test_client);
    rest_compile.run_payload_rest(p_request_name => 'log_success_test.sql',
                                  p_payload      => clob_to_blob_utf8(to_clob('begin null; end;' || chr(10) || '/' || chr(10))),
                                  p_content_type => 'text/plain');

    l_row := logged_row(l_after_id);
    ut.expect(l_row.rcl_endpoint).to_equal('compile');
    ut.expect(l_row.rcl_file_name).to_equal('log_success_test.sql');
    ut.expect(l_row.rcl_payload_size).to_equal(19);
    -- shasum -a 256 of the 19 bytes 'begin null; end;\n/\n'
    ut.expect(l_row.rcl_payload_sha256).to_equal('fda11a2aefa3fbc945f0596b28c10932c358e211e96da8b9ba56e84f90ae8bc5');
    ut.expect(l_row.rcl_result).to_equal('SUCCESS');
    ut.expect(l_row.rcl_http_status).to_equal(200);
    ut.expect(l_row.rcl_client).to_equal(c_test_client);
    ut.expect(l_row.rcl_remote_ip).to_equal(c_test_ip);
    ut.expect(l_row.rcl_time).to_be_not_null;
  end;

  procedure empty_compile_logs_zero_size is
    l_after_id number := last_log_id;
    l_row      rest_compile_logs%rowtype;
  begin
    rest_compile.set_request_token(c_test_token, c_test_client);
    rest_compile.run_payload_rest(p_request_name => 'log_empty_test.sql',
                                  p_payload      => null,
                                  p_content_type => 'text/plain');

    l_row := logged_row(l_after_id);
    ut.expect(l_row.rcl_endpoint).to_equal('compile');
    ut.expect(l_row.rcl_payload_size).to_equal(0);
    -- shasum -a 256 of zero bytes
    ut.expect(l_row.rcl_payload_sha256).to_equal('e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855');
    ut.expect(l_row.rcl_result).to_equal('SUCCESS');
  end;

  procedure oauth_client_logged_by_name is
    l_after_id  number := last_log_id;
    l_row       rest_compile_logs%rowtype;
    l_client_id user_ords_clients.client_id%type;
  begin
    begin
      select client_id
        into l_client_id
        from user_ords_clients
       where name = 'DBFLOW_REST_COMPILE_API_CLIENT';
    exception
      when no_data_found then
        return; -- token-only install: no OAuth client to look up
    end;

    rest_compile.set_request_token(c_test_token, l_client_id);
    rest_compile.run_payload_rest(p_request_name => 'log_client_test.sql',
                                  p_payload      => clob_to_blob_utf8(to_clob('begin null; end;' || chr(10) || '/' || chr(10))),
                                  p_content_type => 'text/plain');

    l_row := logged_row(l_after_id);
    ut.expect(l_row.rcl_client).to_equal('DBFLOW_REST_COMPILE_API_CLIENT');
  end;

  procedure failing_compile_logs_error_row is
    l_after_id number := last_log_id;
    l_row      rest_compile_logs%rowtype;
  begin
    rest_compile.set_request_token(c_test_token, c_test_client);
    -- a zip with two files is rejected: the response is an error JSON
    rest_compile.run_payload_rest(p_request_name => 'log_error_test.zip',
                                  p_payload      => create_zip_payload(p_file_name           => 'a.sql',
                                                                       p_file_content        => to_clob('select 1 from dual;'),
                                                                       p_second_file_name    => 'b.sql',
                                                                       p_second_file_content => to_clob('select 2 from dual;')),
                                  p_content_type => 'application/zip');

    l_row := logged_row(l_after_id);
    ut.expect(l_row.rcl_endpoint).to_equal('compile');
    ut.expect(l_row.rcl_file_name).to_equal('log_error_test.zip');
    ut.expect(l_row.rcl_result).to_equal('ERROR');
    -- the error JSON is sent with HTTP 200 (clients read success:false)
    ut.expect(l_row.rcl_http_status).to_equal(200);
    ut.expect(l_row.rcl_payload_size).to_be_greater_than(0);
  end;

  procedure wrong_token_logs_401_row is
    l_after_id number := last_log_id;
    l_row      rest_compile_logs%rowtype;
  begin
    rest_compile.set_request_token('not-the-client-token', null);
    rest_compile.run_payload_rest(p_request_name => 'log_401_test.sql',
                                  p_payload      => clob_to_blob_utf8(to_clob('begin null; end;' || chr(10) || '/' || chr(10))),
                                  p_content_type => 'text/plain');

    l_row := logged_row(l_after_id);
    ut.expect(l_row.rcl_endpoint).to_equal('compile');
    ut.expect(l_row.rcl_file_name).to_equal('log_401_test.sql');
    ut.expect(l_row.rcl_result).to_equal('ERROR');
    ut.expect(l_row.rcl_http_status).to_equal(401);
    ut.expect(l_row.rcl_client).to_be_null;
    ut.expect(l_row.rcl_remote_ip).to_equal(c_test_ip);
  end;

  procedure compile_schema_logs_row is
    l_after_id number := last_log_id;
    l_row      rest_compile_logs%rowtype;
  begin
    rest_compile.set_request_token(c_test_token, c_test_client);
    rest_compile.compile_schema_rest(p_compile_all      => 'FALSE',
                                     p_db_folder        => null,
                                     p_enable_warnings  => null,
                                     p_warning_string   => null,
                                     p_warning_excludes => null);

    l_row := logged_row(l_after_id);
    ut.expect(l_row.rcl_endpoint).to_equal('compileschema');
    ut.expect(l_row.rcl_result).to_equal('SUCCESS');
    ut.expect(l_row.rcl_http_status).to_equal(200);
    ut.expect(l_row.rcl_payload_size).to_be_null;
    ut.expect(l_row.rcl_payload_sha256).to_be_null;
  end;

  -- #130's 400 for an invalid enable-warnings value goes through
  -- set_http_status, so the log row records it (#132)
  procedure compile_schema_invalid_warnings_logs_400_row is
    l_after_id number := last_log_id;
    l_row      rest_compile_logs%rowtype;
  begin
    rest_compile.set_request_token(c_test_token, c_test_client);
    rest_compile.compile_schema_rest(p_compile_all      => 'FALSE',
                                     p_db_folder        => null,
                                     p_enable_warnings  => q'[alter session set plsql_warnings='ENABLE:ALL']',
                                     p_warning_string   => null,
                                     p_warning_excludes => null);

    l_row := logged_row(l_after_id);
    ut.expect(l_row.rcl_endpoint).to_equal('compileschema');
    ut.expect(l_row.rcl_result).to_equal('ERROR');
    ut.expect(l_row.rcl_http_status).to_equal(400);
    ut.expect(l_row.rcl_client).to_equal(c_test_client);
  end;

  procedure impapp_wrong_token_logs_401_row is
    l_after_id number := last_log_id;
    l_row      rest_compile_logs%rowtype;
  begin
    rest_compile.set_request_token('not-the-client-token', null);
    rest_compile.import_app_rest(p_app_file_content => impapp_marker_payload,
                                 p_to_workspace     => null,
                                 p_to_schema        => null,
                                 p_application_id   => unused_app_id);

    l_row := logged_row(l_after_id);
    ut.expect(l_row.rcl_endpoint).to_equal('impapp');
    ut.expect(l_row.rcl_result).to_equal('ERROR');
    ut.expect(l_row.rcl_http_status).to_equal(401);
    ut.expect(l_row.rcl_remote_ip).to_equal(c_test_ip);
    expect_nothing_imported;
  end;

  procedure rmstaticfile_wrong_token_logs_401_row is
    l_after_id number := last_log_id;
    l_row      rest_compile_logs%rowtype;
  begin
    rest_compile.set_request_token('not-the-client-token', null);
    rest_compile.remove_static_file_rest(p_app_id    => to_char(unused_app_id),
                                         p_file_name => 'rc_log_401_test.js',
                                         p_file_ext  => 'js');

    l_row := logged_row(l_after_id);
    ut.expect(l_row.rcl_endpoint).to_equal('rmstaticfile');
    ut.expect(l_row.rcl_file_name).to_equal('rc_log_401_test.js');
    ut.expect(l_row.rcl_result).to_equal('ERROR');
    ut.expect(l_row.rcl_http_status).to_equal(401);
    ut.expect(l_row.rcl_remote_ip).to_equal(c_test_ip);
  end;

  -- the JSON body of the response in the OWA page buffer
  function response_json return json_object_t is
    l_page htp.htbuf_arr;
    l_rows integer := 99999;
    l_body clob;
    l_in_body boolean := false;
  begin
    owa.get_page(l_page, l_rows);
    for i in 1 .. l_rows loop
      if l_in_body then
        l_body := l_body || l_page(i);
      elsif ltrim(l_page(i)) like '{%' then
        l_in_body := true;
        l_body := l_page(i);
      end if;
    end loop;
    return json_object_t.parse(l_body);
  end;

  procedure wrong_token_answers_unauthorized_json is
    l_response json_object_t;
  begin
    rest_compile.set_request_token('not-the-client-token', null);
    ut.expect(rest_compile.check_client_token).to_be_false;

    l_response := response_json;
    ut.expect(l_response.get_boolean('success')).to_be_false;
    ut.expect(l_response.get_string('error')).to_equal('Unauthorized');
    ut.expect(l_response.get_number('status')).to_equal(401);
    ut.expect(l_response.get_string('message')).to_be_like('%x-dbflow-token%');
  end;

  -- the harness's wrong token (#71) was the right one with a prefix: 70
  -- characters raised ORA-06502 in set_request_token, answered with ORDS 555
  procedure long_token_answers_unauthorized_json is
    l_response json_object_t;
  begin
    rest_compile.set_request_token('wrong-' || rpad('a', 64, 'a') || rpad('b', 4000, 'b'), null);
    ut.expect(rest_compile.check_client_token).to_be_false;

    l_response := response_json;
    ut.expect(l_response.get_number('status')).to_equal(401);
    ut.expect(l_response.get_string('error')).to_equal('Unauthorized');
  end;

end;
/
