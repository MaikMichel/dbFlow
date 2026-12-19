-- ORDS role of the REST module items. Restartable: dbFlow runs every REST
-- file twice (@@file, then /). The roles come first, so this file also
-- ORDS-enables the app schema unless it is already (a hosted run).
declare
  l_count pls_integer;
begin
  select count(*) into l_count from user_ords_schemas;
  if l_count = 0 then
    ords.enable_schema(
        p_enabled             => true,
        p_url_mapping_type    => 'BASE_PATH',
        p_url_mapping_pattern => lower('__APP__'),
        p_auto_rest_auth      => false);
  end if;

  select count(*) into l_count from user_ords_roles where name = 'items_reader';
  if l_count = 0 then
    ords.create_role(p_role_name => 'items_reader');
  end if;
  commit;
end;
/
