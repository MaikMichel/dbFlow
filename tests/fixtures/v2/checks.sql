-- Checks of fixture v2 (tests/fixtures/v2): run after every deployment of v2,
-- the patch on v1 as well as an init.
--
--   sqlplus -s -L <user>/<pwd>@<tns> @checks.sql <data_schema> <logic_schema> <app_schema> <app_id> <workspace>
--
-- Every failed check raises ORA-20001 with what failed; whenever sqlerror
-- makes that a non-zero exit.
--
-- Needs no special privileges: only user_*/all_* views filtered by owner,
-- apex_* views and the ORDS user_ords_* views, so it also runs as the
-- restricted SINGLE schema itself (a hosted run). The ORDS user_ views only
-- show the current user's modules: run as another user (the harness user over
-- SQLNET), the REST check reads ords_metadata.ords_module_services instead,
-- filtered by owner like an all_ view.
whenever sqlerror exit failure
whenever oserror exit failure
set serveroutput on feedback off verify off heading off

define data_schema  = '&1'
define logic_schema = '&2'
define app_schema   = '&3'
define app_id       = '&4'
define workspace    = '&5'

declare
  c_data   constant varchar2(128) := upper('&data_schema');
  c_logic  constant varchar2(128) := upper('&logic_schema');
  c_app    constant varchar2(128) := upper('&app_schema');
  c_app_id constant number        := to_number('&app_id');
  c_ws     constant varchar2(255) := upper('&workspace');

  procedure fail(p_what in varchar2) is
  begin
    raise_application_error(-20001, p_what);
  end fail;

  procedure expect_valid(p_owner in varchar2, p_name in varchar2, p_type in varchar2) is
    l_status all_objects.status%type;
  begin
    select status into l_status
      from all_objects
     where owner = p_owner and object_name = p_name and object_type = p_type;
    if l_status != 'VALID' then
      fail(p_type||' '||p_owner||'.'||p_name||' is '||l_status);
    end if;
  exception
    when no_data_found then
      fail(p_type||' '||p_owner||'.'||p_name||' is missing');
  end expect_valid;

  procedure expect_count(p_what in varchar2, p_actual in number, p_expected in number) is
  begin
    if p_actual is null or p_actual != p_expected then
      fail(p_what||' is '||nvl(to_char(p_actual), 'NULL')||', expected '||p_expected);
    end if;
  end expect_count;

  function query_count(p_sql in varchar2) return number is
    l_count number;
  begin
    execute immediate p_sql into l_count;
    return l_count;
  end query_count;

  -- handlers of the app schema's REST module p_module with pattern p_pattern and method p_method
  function rest_handler_count(p_module in varchar2, p_pattern in varchar2, p_method in varchar2) return number is
  begin
    if sys_context('userenv', 'current_user') = c_app then
      return query_count(
        'select count(*)
           from user_ords_modules m
           join user_ords_templates t on t.module_id = m.id
           join user_ords_handlers h on h.template_id = t.id
          where m.name = '''||p_module||''' and t.uri_template = '''||p_pattern||''' and h.method = '''||p_method||'''');
    end if;
    return query_count(
      'select count(*)
         from ords_metadata.ords_module_services
        where owner = '''||c_app||''' and name = '''||p_module||''' and pattern = '''||p_pattern||''' and method = '''||p_method||'''');
  end rest_handler_count;

  function q(p_owner in varchar2, p_name in varchar2) return varchar2 is
  begin
    return dbms_assert.enquote_name(p_owner, false)||'.'||p_name;
  end q;
begin
  -- data
  expect_valid(c_data, 'ITEM_SEQ',        'SEQUENCE');
  expect_valid(c_data, 'T_ITEM',          'TABLE');
  expect_valid(c_data, 'T_ITEM_PK',       'INDEX');
  expect_valid(c_data, 'T_ITEM_CODE_IDX', 'INDEX');
  expect_valid(c_data, 'T_TAG',           'TABLE');

  -- T_ITEM.NOTE (tables_ddl/t_item.1.sql), its comment (t_item.2.sql) and check constraint
  expect_count(c_data||'.T_ITEM.NOTE',
    query_count('select count(*) from all_tab_columns
                  where owner = '''||c_data||''' and table_name = ''T_ITEM'' and column_name = ''NOTE'''), 1);
  expect_count('comment on '||c_data||'.T_ITEM.NOTE',
    query_count('select count(*) from all_col_comments
                  where owner = '''||c_data||''' and table_name = ''T_ITEM'' and column_name = ''NOTE''
                    and comments = ''Free text note of an item'''), 1);
  expect_count('enabled check constraint '||c_data||'.T_ITEM_NOTE_CHK',
    query_count('select count(*) from all_constraints
                  where owner = '''||c_data||''' and table_name = ''T_ITEM'' and constraint_name = ''T_ITEM_NOTE_CHK''
                    and constraint_type = ''C'' and status = ''ENABLED'''), 1);

  -- logic
  expect_valid(c_logic, 'PKG_ITEM',   'PACKAGE');
  expect_valid(c_logic, 'PKG_ITEM',   'PACKAGE BODY');
  expect_valid(c_logic, 'V_ITEM',     'VIEW');

  -- views/v_item_old.sql is deleted, ddl/patch/post drops the view
  expect_count(c_logic||'.V_ITEM_OLD (dropped in v2)',
    query_count('select count(*) from all_objects
                  where owner = '''||c_logic||''' and object_name = ''V_ITEM_OLD'''), 0);

  expect_count('INVALID objects in '||c_data||', '||c_logic||', '||c_app,
    query_count('select count(*) from all_objects
                  where owner in ('''||c_data||''', '''||c_logic||''', '''||c_app||''')
                    and status != ''VALID'''), 0);

  -- seed rows (dml/init), read through the logic
  expect_count('rows in '||c_data||'.T_ITEM', query_count('select count(*) from '||q(c_data, 't_item')), 3);
  expect_count(c_logic||'.PKG_ITEM.ITEM_COUNT', query_count('select '||q(c_logic, 'pkg_item')||'.item_count from dual'), 3);
  expect_count('rows in '||c_logic||'.V_ITEM', query_count('select count(*) from '||q(c_logic, 'v_item')), 3);

  -- the rows dml/patch/post updated (an init seeds them that way)
  expect_count('rows in '||c_logic||'.V_ITEM with note ''note ''||code',
    query_count('select count(*) from '||q(c_logic, 'v_item')||' where note = ''note ''||code'), 3);

  -- the new function of PKG_ITEM
  declare
    l_note varchar2(200);
  begin
    execute immediate 'select '||q(c_logic, 'pkg_item')||'.item_note(''B'') from dual' into l_note;
    if l_note is null or l_note != 'note B' then
      fail(c_logic||'.PKG_ITEM.ITEM_NOTE(''B'') is '||nvl(l_note, 'NULL')||', expected note B');
    end if;
  end;

  -- APEX app, its page and the page process calling PKG_ITEM
  expect_count('APEX app '||c_app_id||' in workspace '||c_ws||' parsed by '||c_app,
    query_count('select count(*) from apex_applications
                  where application_id = '||c_app_id||' and workspace = '''||c_ws||''' and owner = '''||c_app||''''), 1);
  expect_count('page 1 "Items with notes" of APEX app '||c_app_id,
    query_count('select count(*) from apex_application_pages
                  where application_id = '||c_app_id||' and page_id = 1 and page_name = ''Items with notes'''), 1);
  expect_count('page 1 process of APEX app '||c_app_id||' calling PKG_ITEM.ITEM_COUNT and PKG_ITEM.ITEM_NOTE',
    query_count('select count(*) from apex_application_page_proc
                  where application_id = '||c_app_id||' and page_id = 1
                    and upper(process_source) like ''%PKG_ITEM.ITEM_COUNT%''
                    and upper(process_source) like ''%PKG_ITEM.ITEM_NOTE%'''), 1);

  -- REST module items, its handler and the new one
  expect_count('REST module items, GET list, of '||c_app, rest_handler_count('items', 'list', 'GET'), 1);
  expect_count('REST module items, GET notes, of '||c_app, rest_handler_count('items', 'notes', 'GET'), 1);

  dbms_output.put_line('checks of fixture v2 passed');
end;
/
exit
