create or replace view v_item_old as
  select item_id, label
    from __DATA__.t_item;
