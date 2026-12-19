-- ORDS role of the REST module items. Restartable: dbFlow runs every REST
-- file twice (@@file, then /). The app schema must be ORDS-enabled already
-- (the harness does it in step 1, a project in db/_setup).
declare
  l_count pls_integer;
begin
  select count(*) into l_count from user_ords_roles where name = 'items_reader';
  if l_count = 0 then
    ords.create_role(p_role_name => 'items_reader');
  end if;
  commit;
end;
/
