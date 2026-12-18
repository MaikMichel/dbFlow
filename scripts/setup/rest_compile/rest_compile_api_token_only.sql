-- rest_compile_api_token_only.sql
-- Run this instead of rest_compile_api_client.sql when you do NOT want OAuth.
-- No role, no privilege, no OAuth client is created.
-- Copy the printed REST_CLIENT_TOKEN value into apply.env and set REST_USES_OAUTH=FALSE.
-- To remove an existing ORDS privilege that would otherwise block requests, run
-- disable_oauth_protection.sql beforehand.
declare
  C_PLACEHOLDER  constant varchar2(100) := 'https://<ords-host>/ords/';
  l_workspace    varchar2(200);
  l_client_token varchar2(64);
  l_instance_url varchar2(4000);
  l_ords_alias   varchar2(200);
begin
  -- ORDS serves the module under the schema's URL mapping pattern (alias), not the workspace
  begin
    select pattern
      into l_ords_alias
      from user_ords_schemas;
  exception
    when no_data_found then
      raise_application_error(-20000, 'Schema '||sys_context('USERENV', 'CURRENT_USER')
        ||' is not ORDS-enabled: REST-enable the schema first (ords.enable_schema), then run this script again.');
  end;

  -- outside APEX (SQLcl, SQL*Plus) there is no instance URL
  l_instance_url := apex_mail.get_instance_url;

  select workspace
    into l_workspace
    from apex_workspaces
   where rownum = 1;

  select lower(rawtohex(
             standard_hash(
                 sys_context('USERENV', 'CURRENT_USER') ||
                 '|' ||
                 l_workspace,
                 'SHA256'
             )
         ))
    into l_client_token
    from dual;

  dbms_output.put_line('# put the following lines into apply.env and modify URL if needed');
  if l_instance_url is null then
    l_instance_url := C_PLACEHOLDER;
    dbms_output.put_line('# instance URL could not be found outside APEX: replace '||C_PLACEHOLDER||' with your ORDS base URL');
  end if;
  dbms_output.put_line('REST_SQL_URL="'||l_instance_url||l_ords_alias||'/dbflow/deploy"');
  dbms_output.put_line('REST_CLIENT_TOKEN="'||l_client_token||'"');
  dbms_output.put_line('REST_USES_OAUTH=FALSE');
end;
/
