declare
  C_CLIENT_NAME   constant varchar2(100) := 'DBFLOW_REST_COMPILE_API_CLIENT';
  C_ROLE_NAME     constant varchar2(100) := 'DBFLOW_REST_COMPILE_API_ROLE';
  l_client_row    user_ords_clients%rowtype;
  l_exists        number;
  l_has_role      number;
  l_workspace     varchar2(200);
  l_basic_plain   varchar2(4000);
  l_basic_b64     varchar2(4000);
  C_PLACEHOLDER   constant varchar2(100) := 'https://<ords-host>/ords/';
  l_instance_url  varchar2(4000);
  l_ords_alias    varchar2(200);
  l_support_email varchar2(4000);
begin
  -- ORDS serves the module and the token endpoint under the schema's URL mapping pattern (alias), not the workspace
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

  -- APEX user in SQL Workshop, schema user outside APEX (SQLcl, SQL*Plus).
  -- ORDS requires an email address: without an @ build one under the reserved TLD .invalid,
  -- with - for _ in the domain, as ORDS rejects underscores there
  l_support_email := coalesce(v('APP_USER'), user);
  if instr(l_support_email, '@') = 0 then
    l_support_email := lower(l_support_email) || '@' || replace(lower(l_workspace), '_', '-') || '.invalid';
  end if;

  select count(*)
    into l_exists
    from user_ords_clients
   where name = C_CLIENT_NAME;

  if l_exists = 0 then 
    oauth.create_client(
      p_name            => C_CLIENT_NAME,
      p_grant_type      => 'client_credentials',      
      p_description     => 'Internal API client to use with dbFlow',
      p_support_email   => l_support_email,
      p_privilege_names => 'DBFLOW_REST_COMPILE_API_PRIV'
    );

    commit;
  end if;

  -- on every run, not only for a new client (#75): a client that lost the role
  -- (e.g. ords.delete_role) gets it back, so this script is the way from token
  -- only mode back to OAuth mode
  select count(*)
    into l_has_role
    from user_ords_client_roles
   where client_name = C_CLIENT_NAME
     and role_name = C_ROLE_NAME;

  if l_has_role = 0 then
    oauth.grant_client_role(
      p_client_name => C_CLIENT_NAME,
      p_role_name   => C_ROLE_NAME
    );

    commit;
  end if;

  select *
    into l_client_row
    from user_ords_clients 
   where name = C_CLIENT_NAME; 

  l_basic_plain := l_client_row.client_id || ':' || l_client_row.client_secret;
  l_basic_b64 := utl_raw.cast_to_varchar2(
    utl_encode.base64_encode(
      utl_i18n.string_to_raw(l_basic_plain, 'AL32UTF8')
    )
  );
  l_basic_b64 := replace(replace(l_basic_b64, chr(10), ''), chr(13), '');

  dbms_output.put_line('# put the following lines into apply.env and modify URL if needed');
  if l_instance_url is null then
    l_instance_url := C_PLACEHOLDER;
    dbms_output.put_line('# instance URL could not be found outside APEX: replace '||C_PLACEHOLDER||' with your ORDS base URL');
  end if;
  dbms_output.put_line('REST_SQL_URL="'||l_instance_url||l_ords_alias||'/dbflow/deploy"');
  dbms_output.put_line('REST_OAUTH_TOKEN_URL="'||l_instance_url||l_ords_alias||'/oauth/token"');
  dbms_output.put_line('REST_OAUTH_BASIC_B64="'||l_basic_b64||'"');
  -- the token only on a first install, else a line that it is unchanged (docs/adr/0001)
  rest_compile.install_client_token;
  dbms_output.put_line('REST_USES_OAUTH=TRUE');
end;
/

