create or replace view v_item as
  select item_id, code, label
    from __DATA__.t_item;
