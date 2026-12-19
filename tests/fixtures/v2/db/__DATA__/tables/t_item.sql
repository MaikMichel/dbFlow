create table t_item (
  item_id  number default on null item_seq.nextval not null,
  code     varchar2(30 char)  not null,
  label    varchar2(100 char) not null,
  note     varchar2(200 char)
);

comment on table t_item is 'Items of the dbFlow test fixture';
comment on column t_item.note is 'Free text note of an item';
