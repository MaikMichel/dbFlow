-- the grants of the objects new in v2 (an init gets them from ddl/init);
-- one grant per line, owner-qualified, grantee a token: tests/lib/fixture.sh
grant select on __DATA__.t_tag to __APP__;
