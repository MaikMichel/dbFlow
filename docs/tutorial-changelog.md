# 5. Changelog and release notes { #changelog-and-release-notes }

**Goal:** every release brings a changelog made from your commit messages, and release notes you wrote yourself. Both are stored in a table, so that your application can show them.

**You need:** the result of [First project](tutorial-first-project.md).

All `cd` commands on this page start in the folder `todos`.

```bash
cd sources
git checkout develop
```

## 1. Describe your commit messages

Add these lines to the end of `build.env`:

```bash title="build.env"
CHANGELOG_SCHEMA=todo
INTENT_PREFIXES=( Feat Fix )
INTENT_NAMES=( Features Fixes )
INTENT_ELSE="Others"
```

Commits that start with `Feat` are listed under "Features", those with `Fix` under "Fixes", all others under "Others".

## 2. A table for the texts

```sql title="db/todo/tables/release_texts.sql"
create table release_texts (
  rt_version   varchar2(50 char)    not null,
  rt_kind      varchar2(20 char)    not null,
  rt_content   blob                 not null,
  rt_date      date default sysdate not null
);

comment on table release_texts is 'Changelog and release notes of every release';
```

## 3. Two templates

dbFlow runs a template at the end of the deployment. It hands over the file as `l_bin` and its name as `l_file_name`. What you do with them is up to you. Here, they go into the table:

```sql title="reports/changelog/template.sql"
declare
  -- l_file_name is changelog_<mode>_<version>.md
  l_version  varchar2(50 char) := regexp_replace(l_file_name, '^.*_(init|patch)_(.*)\.md$', '\2');
begin
  delete from release_texts
   where rt_version = l_version
     and rt_kind    = 'changelog';

  insert into release_texts (rt_version, rt_kind, rt_content)
  values (l_version, 'changelog', l_bin);
end;
```

```sql title="reports/release_notes/template.sql"
declare
  -- l_file_name is release_notes_<mode>_<version>.md
  l_version  varchar2(50 char) := regexp_replace(l_file_name, '^.*_(init|patch)_(.*)\.md$', '\2');
begin
  delete from release_texts
   where rt_version = l_version
     and rt_kind    = 'release notes';

  insert into release_texts (rt_version, rt_kind, rt_content)
  values (l_version, 'release notes', l_bin);
end;
```

A template has **no** `/` at its end, because dbFlow puts it into a larger block.

```bash
git add .
git commit -m "Feat: store changelog and release notes in the database"
```

## 4. Write release notes

The file name must start with `release_note_`:

```md title="reports/release_notes/release_note_1.4.0.md"
## Version 1.4.0

You can now read here what changed in each version.
```

```bash
git add .
git commit -m "Fix: tell the users about the new version page"
```

## 5. Install it in development

This time, name the start of the patch: two commits back. A patch built with `--cached` would have no changelog, because there are no commits yet.

```bash
.dbFlow/build.sh --patch --version 1.4.0 --start HEAD~2 --apply
```

## 6. Deploy to production

Answer `N` to the question about the tag:

```bash
git checkout master
git merge develop
.dbFlow/build.sh --patch --version 1.4.0
git checkout develop
cd ../instances/prod
.dbFlow/apply.sh --patch --version 1.4.0
.dbFlow/exec-sql.sh todo "select rt_version, rt_kind from release_texts;"
```

Both texts are in the table. The files are also in the log folder:

```bash
cat _logs/success/1.4.0/changelog_patch_1.4.0.md
```

```md
# Changelog

## 1.4.0 (2026-12-25)

### Features

* store changelog and release notes in the database


### Fixes

* tell the users about the new version page
```

## What happened

- The **changelog** contains the commits between the start and the end of the patch, without the prefix.
- The **release notes** contain the files that changed in the patch. An init release contains all of them.
- With `TICKET_MATCH` and `TICKET_URL`, ticket numbers in the commit messages become links.

**More about this:** [Changelogs](features.md#generating-changelogs) · [Release notes](features.md#generating-release-notes)
