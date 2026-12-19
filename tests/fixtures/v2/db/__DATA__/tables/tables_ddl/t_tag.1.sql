-- T_TAG is new in this patch, so dbFlow must leave this file out: it would
-- fail (ORA-01430) after t_tag.sql
alter table t_tag add (name varchar2(50 char));
