-- Stub checks of fixture v2 (#70; the real fixtures and checks come with #65).
-- Run as SYSTEM after every deployment of v2:
--   sqlplus -s -L system/<pwd>@db:1521/FREEPDB1 @checks.sql <data-schema> <logic-schema> <app-schema>
-- Raises an error (exit failure) if an object is missing or not VALID, or if
-- the deployed logic is not v2.
whenever sqlerror exit failure
whenever oserror exit failure
set serveroutput on feedback off verify off heading off
variable data  varchar2(128)
variable logic varchar2(128)
variable app   varchar2(128)
exec :data := upper('&1'); :logic := upper('&2'); :app := upper('&3');

declare
  l_version number;

  procedure expect(p_owner in varchar2, p_name in varchar2, p_type in varchar2) is
    l_status all_objects.status%type;
  begin
    select status into l_status
      from all_objects
     where owner = p_owner and object_name = p_name and object_type = p_type;
    if l_status != 'VALID' then
      raise_application_error(-20001, p_type||' '||p_owner||'.'||p_name||' is '||l_status);
    end if;
  exception
    when no_data_found then
      raise_application_error(-20001, p_type||' '||p_owner||'.'||p_name||' is missing');
  end expect;
begin
  expect(:data,  'STUB_ITEMS',   'TABLE');
  expect(:data,  'STUB_TAGS',    'TABLE');
  expect(:logic, 'STUB_API',     'PACKAGE');
  expect(:logic, 'STUB_API',     'PACKAGE BODY');
  expect(:app,   'STUB_INFO_V',  'VIEW');

  execute immediate 'begin :v := '||dbms_assert.enquote_name(:logic)||'.stub_api.fixture_version; end;' using out l_version;
  if l_version != 2 then
    raise_application_error(-20001, 'stub_api.fixture_version is '||l_version||', expected 2');
  end if;
  execute immediate 'select fixture_version from '||dbms_assert.enquote_name(:app)||'.stub_info_v' into l_version;
  if l_version != 2 then
    raise_application_error(-20001, 'stub_info_v.fixture_version is '||l_version||', expected 2');
  end if;

  dbms_output.put_line('checks v2 passed');
end;
/
exit
