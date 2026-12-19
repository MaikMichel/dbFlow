-- the sample grants of the data part
grant select on __DATA__.t_s to __LOGIC__;
  GRANT select, insert ON __DATA__.t_s TO __APP__ with grant option;
grant select on t_s to public;
