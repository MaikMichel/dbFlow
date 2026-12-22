-- safe to re-run (#75): the role is created only when it is missing
declare
    C_ROLE_NAME constant varchar2(100) := 'DBFLOW_REST_COMPILE_API_ROLE';
    l_exists    number;
begin
    select count(*)
      into l_exists
      from user_ords_roles
     where name = C_ROLE_NAME;

    -- Define role
    if l_exists = 0 then
        ords.create_role(
            p_role_name => C_ROLE_NAME
        );
        commit;
    end if;
end;
/
