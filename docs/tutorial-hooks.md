# 4. Hooks { #hooks }

**Goal:** three scripts of your own run with every deployment. One writes a row into a table, one runs only for patches, and one checks each changed table.

**You need:** the result of [First project](tutorial-first-project.md).

All `cd` commands on this page start in the folder `todos`.

```bash
cd sources
git checkout develop
```

## 1. A table for the deployments

```sql title="db/todo/tables/deployments.sql"
create table deployments (
  dep_version   varchar2(50 char)    not null,
  dep_mode      varchar2(10 char)    not null,
  dep_stage     varchar2(50 char)    not null,
  dep_at        date default sysdate not null
);

comment on table deployments is 'One row per deployment, written by a hook';
```

## 2. A hook at the end of every deployment

```sql title=".hooks/post/010_todo_log_deployment.sql"
insert into deployments (dep_version, dep_mode, dep_stage)
values ('^VERSION', '^MODE', '^STAGE');

commit;
```

- The folder `.hooks/post` means: at the end of every deployment.
- The file name contains `todo`, the name of the schema. That is how dbFlow knows where to run it. **Without the schema name, the hook is skipped.**
- `^VERSION` and `^MODE` always exist. `^STAGE` comes from `apply.env`, and you have to allow it there. Add this line to `sources/apply.env` **and** to `instances/prod/apply.env`:

```bash title="apply.env"
VAR_LIST="STAGE"
```

## 3. A hook only for patches

A file in the subfolder `patch` runs only in a patch, one in `init` only in an init:

```sql title=".hooks/pre/patch/010_todo_count_tasks.sql"
select count(*) as tasks_before_the_patch
  from tasks;
```

## 4. A hook for each table

A hook of the schema whose name ends in `.tables.sql` is called once for every changed table. It gets the version, the mode and the file name of the table as `^1`, `^2` and `^3`. This one reports tables without a comment:

```sql title="db/todo/.hooks/post/010_check_comments.tables.sql"
set define '^'
set verify off
set serveroutput on

declare
  l_table  varchar2(128 char) := upper(replace('^3', '.sql'));
  l_count  number;
begin
  select count(*)
    into l_count
    from user_tab_comments
   where table_name = l_table
     and comments is not null;

  if l_count = 0 then
    dbms_output.put_line('MISSING COMMENT: table ' || l_table);
  else
    dbms_output.put_line('Comment found: table ' || l_table);
  end if;
end;
/

undefine 1
undefine 2
undefine 3
```

## 5. Try it in development

```bash
git add .
.dbFlow/build.sh --patch --version 1.3.0 --cached --apply
```

The output shows all three hooks, among other lines:

```
executing hook file .hooks/pre/patch/010_todo_count_tasks.sql in todo
running .hooks/post/010_check_comments.tables.sql with table set
Comment found: table DEPLOYMENTS
executing hook file .hooks/post/010_todo_log_deployment.sql in todo
```

## 6. Deploy to production

Commit, merge and build. Answer `N` to the question about the tag:

```bash
git commit -m "Feat: log every deployment"
git checkout master
git merge develop
.dbFlow/build.sh --patch --version 1.3.0
git checkout develop
```

```bash
cd ../instances/prod
.dbFlow/apply.sh --patch --version 1.3.0
.dbFlow/exec-sql.sh todo "select dep_version, dep_mode, dep_stage from deployments;"
```

The result is one row: version `1.3.0`, mode `patch`, stage `master`.

## What happened

- All hooks are part of **every** artifact, whether they changed or not. From now on, each deployment writes a row.
- So a hook must work with every release. It may only use tables that already exist when it runs.
- An SQL error in a hook stops the deployment, like any other error.

**More about this:** [Hooks](concept.md#hooks) · [Variables in hooks](features.md#usage-of-environment-variables)
