alter table t_item add constraint t_item_note_chk check (note is null or note like 'note %');
