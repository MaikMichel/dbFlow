create or replace package body pkg_item as

  function item_count return number is
    l_count number;
  begin
    select count(*) into l_count from __DATA__.t_item;
    return l_count;
  end item_count;

  function item_label(p_code in varchar2) return varchar2 is
    l_label __DATA__.t_item.label%type;
  begin
    select label into l_label from __DATA__.t_item where code = p_code;
    return l_label;
  end item_label;

  function item_note(p_code in varchar2) return varchar2 is
    l_note __DATA__.t_item.note%type;
  begin
    select note into l_note from __DATA__.t_item where code = p_code;
    return l_note;
  end item_note;

end pkg_item;
/
