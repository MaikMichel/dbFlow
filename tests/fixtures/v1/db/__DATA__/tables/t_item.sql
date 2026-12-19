create table t_item (
  item_id  number default on null item_seq.nextval not null,
  code     varchar2(30 char)  not null,
  label    varchar2(100 char) not null
);

comment on table t_item is 'Items of the dbFlow test fixture';
