-- ORDS privilege protecting the REST module items (by pattern, so redefining
-- the module keeps it protected)
begin
  ords.define_privilege(
      p_privilege_name => 'items_read',
      p_roles          => owa.vc_arr(1 => 'items_reader'),
      p_patterns       => owa.vc_arr(1 => '/items/*'),
      p_label          => 'Read items',
      p_description    => 'Read the items of the dbFlow fixture');
  commit;
end;
/
