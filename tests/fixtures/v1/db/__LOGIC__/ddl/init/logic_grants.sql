-- one grant per line, owner-qualified, grantee a token: tests/lib/fixture.sh
-- leaves a grant out where owner and grantee are the same schema
grant execute on __LOGIC__.pkg_item to __APP__;
grant select on __LOGIC__.v_item to __APP__;
grant select on __LOGIC__.v_item_old to __APP__;
