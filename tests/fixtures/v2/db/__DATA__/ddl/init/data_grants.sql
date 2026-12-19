-- one grant per line, owner-qualified, grantee a token: tests/lib/fixture.sh
-- leaves a grant out where owner and grantee are the same schema
grant select, insert, update, delete on __DATA__.t_item to __LOGIC__ with grant option;
grant select on __DATA__.t_item to __APP__;
grant select on __DATA__.item_seq to __APP__;
grant select on __DATA__.t_tag to __APP__;
