-- REST module items of the dbFlow fixture: GET on V_ITEM (list, and notes since v2)
begin
  ords.define_module(
      p_module_name    => 'items',
      p_base_path      => '/items/',
      p_items_per_page => 25,
      p_status         => 'PUBLISHED',
      p_comments       => null);
  ords.define_template(
      p_module_name    => 'items',
      p_pattern        => 'list',
      p_priority       => 0,
      p_etag_type      => 'HASH',
      p_etag_query     => null,
      p_comments       => null);
  ords.define_handler(
      p_module_name    => 'items',
      p_pattern        => 'list',
      p_method         => 'GET',
      p_source_type    => 'json/collection',
      p_items_per_page => 25,
      p_mimes_allowed  => null,
      p_comments       => null,
      p_source         =>
'select item_id, code, label
  from __LOGIC__.v_item
 order by item_id');

  ords.define_template(
      p_module_name    => 'items',
      p_pattern        => 'notes',
      p_priority       => 0,
      p_etag_type      => 'HASH',
      p_etag_query     => null,
      p_comments       => null);
  ords.define_handler(
      p_module_name    => 'items',
      p_pattern        => 'notes',
      p_method         => 'GET',
      p_source_type    => 'json/collection',
      p_items_per_page => 25,
      p_mimes_allowed  => null,
      p_comments       => null,
      p_source         =>
'select code, note
  from __LOGIC__.v_item
 order by code');

  commit;
end;
/
