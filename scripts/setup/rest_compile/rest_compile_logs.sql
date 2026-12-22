-- One row per call of a mutating endpoint (compile, compileschema, impapp,
-- rmstaticfile), rejected calls included (#132). Metadata only: no column
-- holds the script content or the payload.
-- An upgrade (re-running the installer) clears the log on purpose (#49): drop
-- the table when it exists, the same on 19c, 21c and 23ai (#75)
begin
    execute immediate 'drop table rest_compile_logs purge';
exception
    when others then
        -- ORA-00942: table or view does not exist
        if sqlcode != -942 then
            raise;
        end if;
end;
/
create table rest_compile_logs (
    rcl_id             number generated always as identity primary key,
    rcl_time           timestamp with time zone default systimestamp not null,
    rcl_endpoint       varchar2(30 char)   not null,
    rcl_file_name      varchar2(4000 char),
    rcl_payload_size   number,
    rcl_payload_sha256 varchar2(64 char),
    rcl_result         varchar2(10 char)   not null
                       constraint rest_compile_logs_result_ck check (rcl_result in ('SUCCESS', 'ERROR')),
    rcl_http_status    number(3)           not null,
    rcl_client         varchar2(255 char),
    rcl_remote_ip      varchar2(255 char)
);
