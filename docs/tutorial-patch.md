# 2. Changing a table { #changing-a-table }

**Goal:** tasks get a due date. You ship the changed table, package and application as a patch, and the data in production stays.

**You need:** the result of [First project](tutorial-first-project.md).

## 1. Add some data to production

So that you can see later that nothing gets lost, add a task to the production database. You can use the application, or do it from the instance directory:

```bash
cd instances/prod
.dbFlow/exec-sql.sh todo "insert into tasks (tsk_title) values ('Read the tutorial');
commit;"
cd ../..
```

All `cd` commands on this page start in the folder `todos`.

## 2. Get the changes

Unpack version 1.1.0 of the demo application over your files:

```bash
cd sources
git checkout develop
curl -o release_2.tar.gz -L https://github.com/MaikMichel/dbFlow-demo-todoapp/archive/refs/tags/1.1.0.tar.gz
tar -xzf release_2.tar.gz --directory="apex" "dbFlow-demo-todoapp-1.1.0/apex" --strip-components=2
tar -xzf release_2.tar.gz --directory="db/todo" "dbFlow-demo-todoapp-1.1.0/db/todo" --strip-components=3
rm release_2.tar.gz
git add .
git status --short
```

```
M  apex/f108/application/create_application.sql
M  apex/f108/application/pages/page_00001.sql
M  apex/f108/application/pages/page_00002.sql
M  db/todo/sources/packages/apx_tasks_util.pkb
A  db/todo/tables/tables_ddl/tasks.1.sql
M  db/todo/tables/tasks.sql
```

The table is changed in **two** files. `tasks.sql` is for databases that do not have the table yet. It got the new column:

```sql
create table tasks (
  ...
  tsk_done_yn          varchar2(1 char) default 'N' not null,
  tsk_due_date         date,
  ...
```

`tasks.1.sql` is for databases that already have it:

```sql
alter table tasks add (
  tsk_due_date         date
);
```

You always need both, see [Changing a table](concept.md#changing-a-table).

## 3. Try the patch in development

`--cached` builds the patch from the files you just staged with `git add`, before you commit them:

```bash
.dbFlow/build.sh --patch --version 1.1.0 --cached --apply
```

Look for these lines in the output. dbFlow skips the `create table` script and runs the other one:

```
... skipped tasks.sql
>>> db/todo/tables/tables_ddl/tasks.1.sql
>>> db/todo/sources/packages/apx_tasks_util.pkb
```

It works, so commit it:

```bash
git commit -m "Feat: tasks have a due date"
```

## 4. Build the patch for production

```bash
git checkout master
git merge develop
```

Look first at what the patch will contain. This builds nothing:

```bash
.dbFlow/build.sh --patch --version 1.1.0 --listfiles
```

It lists the same six files. dbFlow compares the state before and after your merge. Now build it, and answer `N` to the question about the tag:

```bash
.dbFlow/build.sh --patch --version 1.1.0
git checkout develop
```

## 5. Deploy it

```bash
cd ../instances/prod
.dbFlow/apply.sh --patch --version 1.1.0
.dbFlow/exec-sql.sh todo "select tsk_title, tsk_due_date from tasks;"
```

The task is still there, with an empty due date. The application shows version 1.1.0 at the bottom of the page.

## What happened

- A **patch** contains only the files that changed between two commits. Here these were the commits before and after the merge.
- For a table that is already known, a patch runs the scripts in `tables_ddl`. An init would run only `tasks.sql`.
- Only the changed pages of the application are in the patch, too.

**More about this:** [Build a patch](deployment.md#patch) · [New tables and forceddl](deployment.md#option-forceddl) · [Continue after an error](deployment.md#continue-after-an-error)
