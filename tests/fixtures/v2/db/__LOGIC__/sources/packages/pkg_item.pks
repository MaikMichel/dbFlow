create or replace package pkg_item as

  function item_count return number;

  function item_label(p_code in varchar2) return varchar2;

  function item_note(p_code in varchar2) return varchar2;

end pkg_item;
/
