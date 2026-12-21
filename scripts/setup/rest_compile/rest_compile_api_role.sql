-- safe to re-run (#75): the role is created only when it is missing
declare
    l_exists number;
begin
    select count(*)
      into l_exists
      from user_ords_roles
     where name = 'DBFLOW_REST_COMPILE_API_ROLE';

    -- Define role
    if l_exists = 0 then
        ords.create_role(
            p_role_name => 'DBFLOW_REST_COMPILE_API_ROLE'
        );
        commit;
    end if;
end;
/
