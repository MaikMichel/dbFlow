-- restartable, as dbFlow expects of sequences
declare
  l_count pls_integer;
begin
  select count(*) into l_count from user_sequences where sequence_name = 'ITEM_SEQ';
  if l_count = 0 then
    execute immediate 'create sequence item_seq';
  end if;
end;
/
