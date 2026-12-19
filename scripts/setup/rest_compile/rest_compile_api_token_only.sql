-- rest_compile_api_token_only.sql
-- Run this instead of rest_compile_api_client.sql when you do NOT want OAuth.
-- No role, no privilege, no OAuth client is created.
-- Copy the printed lines into apply.env. REST_CLIENT_TOKEN is printed only on the
-- first install; a re-run keeps the token (rest_compile.rotate_client_token makes a new one).
-- To remove an existing ORDS privilege that would otherwise block requests, run
-- disable_oauth_protection.sql beforehand.
declare
  C_PLACEHOLDER  constant varchar2(100) := 'https://<ords-host>/ords/';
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

  dbms_output.put_line('# put the following lines into apply.env and modify URL if needed');
  if l_instance_url is null then
    l_instance_url := C_PLACEHOLDER;
    dbms_output.put_line('# instance URL could not be found outside APEX: replace '||C_PLACEHOLDER||' with your ORDS base URL');
  end if;
  dbms_output.put_line('REST_SQL_URL="'||l_instance_url||l_ords_alias||'/dbflow/deploy"');
  -- the token only on a first install, else a line that it is unchanged (docs/adr/0001)
  rest_compile.install_client_token;
  dbms_output.put_line('REST_USES_OAUTH=FALSE');
end;
/
