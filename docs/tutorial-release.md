# 3. Releasing through the stages { #releasing-through-the-stages }

**Goal:** you add a stage `test` between development and production. `release.sh` merges, builds and tags for you.

**You need:** the result of [First project](tutorial-first-project.md). A third database for the stage `test` is nice to have, but not necessary.

## 1. Add a remote repository

`release.sh` pushes the branches and the tag, so it needs a remote. Usually this is your Git server. For this tutorial, a folder next to your sources is enough. If your project already has a remote, only do the two `git push` lines.

All `cd` commands on this page start in the folder `todos`.

```bash
cd sources
git clone --bare . ../todo.git
git remote add origin ../todo.git
git push -u origin develop
git push -u origin master
```

## 2. Add the branch test

It starts from what is in production now:

```bash
git branch test master
git push -u origin test
```

??? info "If you have a third database"

    Prepare an instance directory for it, as for production in [step 8 of the first tutorial](tutorial-first-project.md#8-prepare-the-production-instance), with `STAGE=test`. Then build an init of the branch `test` and apply it there, so that the database has the same state as production.

## 3. Develop something

A view with all open tasks:

```sql title="db/todo/views/open_tasks.sql"
create or replace view open_tasks as
select tsk_id,
       tsk_title,
       tsk_created_at
  from tasks
 where tsk_done_yn = 'N';
```

Try it in development, commit it and push it:

```bash
git checkout develop
git add .
.dbFlow/build.sh --patch --version 1.2.0 --cached --apply
git commit -m "Feat: view with the open tasks"
git push
```

## 4. Release to test

```bash
.dbFlow/release.sh --source develop --target test --version 1.2.0
```

This one command

1. switches to `test` and merges `develop`,
2. builds the patch and puts it into `_depot/test`,
3. pushes `test`, and tags it with `1.2.0`,
4. switches back to your branch.

At the end it tells you what to do next:

```
go to your instance directory where you host test and apply the following commands/patches
call .dbFlow/apply.sh --patch --version 1.2.0 from your instance folder
```

If you have a database for `test`, do that now.

## 5. Release to production

When the test was successful, release from `test` to `master`:

```bash
.dbFlow/release.sh --source test --target master --version 1.2.0
```

The tag `1.2.0` already exists, on `test`. dbFlow asks whether to move it to `master`. Answer `y`. Then deploy:

```bash
cd ../instances/prod
.dbFlow/apply.sh --patch --version 1.2.0
.dbFlow/exec-sql.sh todo "select count(*) from open_tasks;"
```

## What happened

- Each stage gets **its own patch**, built from the difference on its own branch. If several releases went to `test` before one goes to production, the patch for production contains all of them.
- With `--version minor`, `release.sh` finds the next number itself, from the last version tag. `major` and `patch` work the same way.
- If both branches changed the same lines, the source branch wins **without asking**. So merge a fix you made directly on `master` back into `develop` first.

**More about this:** [release](deployment.md#release) · [Release tests (nightly builds)](deployment.md#release-tests) · [Git Flow to the database](concept.md#git-flow-to-db)
