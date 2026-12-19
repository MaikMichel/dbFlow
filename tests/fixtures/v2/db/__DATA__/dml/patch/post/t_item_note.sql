-- the rows seeded by v1 get the note v2 seeds them with
update t_item set note = 'note '||code where note is null;
commit;
