# The concept { #the-concept }

dbFlow rests on four ideas:

1. **Git Flow**: every stage (test, production, ...) has a branch and a database.
2. **Two kinds of deployment**: *init* installs everything, *patch* installs only what changed.
3. **SmartFS**: the folder of a file decides when it runs.
4. **Depot**: the place where finished releases wait to be deployed.

## From Git Flow to the database { #git-flow-to-db }

### Git Flow in short

![Changes flow from develop through release and test to master](images/gitflow_01.svg)

- You develop on the branch `develop`. Work that is not part of the next release stays in feature branches.
- For a release, `develop` is merged into the next branch, for example `release`. From then on, development can continue without waiting for the release.
- The release moves on from branch to branch, for example `release`, `test`, `master`. Each branch stands for a stage.
- An error found on the way is fixed in the release branch, merged forward, and later merged back into `develop`.
- When the release reaches `master`, it is in production.

You choose the branches. A small project can do with `develop` and `master`.

### What this means for the database { #reflect-db-changes }

Each stage has its own database. In the picture these are `test` and `master`; the other branches share the development database. When you merge into a branch, dbFlow compares two commits, usually the state before and after the merge, and packs the changed files into an artifact. That artifact is then applied to the database of the branch.

![Each merge produces an artifact for the database of the target branch](images/gitflow_02.svg)

You can also name the two commits yourself, as a commit hash or a tag.

## Init and patch { #2-phase-deployment }

| | Init deployment | Patch deployment |
|---|---|---|
| Contains | all files | only the files that changed between two commits |
| Expects | empty schemas | the previous release in the schemas |
| Used for | the first release on a database, and for test databases | every later release |
| Command | `build.sh --init`, `apply.sh --init` | `build.sh --patch`, `apply.sh --patch` |

A production database normally gets **one** init deployment, and only patches after that.

!!! warning "An init deployment and existing objects"

    An init deployment drops nothing by itself. If the schemas are not empty, it stops at the first `create table` that already exists. Only with `CLEAR_SCHEMA_ON_INIT=YES` does it drop every object in the schemas first (see [Schema clearing](deployment.md#schema-clearing)).

### Testing a release before it reaches production

Because the previous release can always be built as an init, you can test the next patch as often as you like:

1. Build an init of what is in production now and apply it to a test database.
2. Build the patch with the changes and apply it on top.
3. If that works, the patch fits what is installed in production.

![Release test: init of the installed version, the patch on top, then an init of the new version](images/nightly_builds.svg)

This is what `release.sh --build` does. It also installs the new version from scratch, as an init. Run every night by a CI server, it is called a nightly build (see [Release tests](deployment.md#release-tests)).

## SmartFS: where files go { #smartfs }

A dbFlow project always has the same folders:

| Folder | What goes in |
|---|---|
| `db` | one folder per database schema with its objects, plus `_setup` for the scripts that create schemas and workspaces |
| `apex` | APEX applications, exported as split files |
| `rest` | ORDS REST modules |
| `reports` | changelog and release note templates, binary files such as report templates |
| `.hooks` | scripts that run before or after every deployment, see [Hooks](#hooks) |
| `static` | static files of APEX applications, managed by [dbFlux](https://marketplace.visualstudio.com/items?itemName=MaikMichel.dbflow) |
| `plugin` | files of APEX plug-ins, managed by dbFlux |

### Project modes { #project-types }

The project mode says how many schemas your project has. You choose it when you generate the project, and it is stored as `PROJECT_MODE` in `build.env`.

![The folders of the three project modes](images/doc_project_modes.svg)

| Project mode | Schemas | Folders under `db/` | Connection |
|---|---|---|---|
| `SINGLE` | one schema | one folder. Its name is only a label | directly as `DB_APP_USER`, the schema itself |
| `MULTI` | three schemas in a three layer model: data, business logic, application | `<project>_data`, `<project>_logic`, `<project>_app` | `DB_APP_USER` is a proxy user that connects through to each schema |
| `FLEX` | any number of schemas, which you choose yourself | one folder per schema, named like the schema | the same proxy connection as `MULTI` |

APEX applications and REST modules belong to the application schema in `SINGLE` and `MULTI`, and the workspace is stored in `build.env`. In `FLEX`, the folders name both: applications are stored in a workspace folder inside a schema folder, and so are static files. REST modules are stored in a schema folder.

Not sure? Start with `SINGLE`. Take `MULTI` when you want to keep data, logic and application apart, and `FLEX` when your schemas already exist or do not fit into three layers.

### Schema folders { #schema-folders }

Every schema folder below `db` has the same structure. You only need the folders you use.

| Folder | What goes in |
|---|---|
| `sequences` | sequences. The scripts must be able to run again |
| `tables` | one `create table` script per table, with its comments, but without constraints and indexes |
| `tables/tables_ddl` | the `alter table` scripts, see [Changing a table](#changing-a-table) |
| `indexes/primaries` | the unique indexes behind primary keys |
| `indexes/uniques` | other unique indexes |
| `indexes/defaults` | all other indexes |
| `constraints/primaries`, `uniques`, `foreigns`, `checks` | constraints by type |
| `contexts` | application contexts |
| `policies` | VPD policies |
| `sources/types`, `packages`, `functions`, `procedures`, `triggers` | PL/SQL. Package specifications end in `.pks`, bodies in `.pkb` |
| `views`, `mviews` | views and materialized views |
| `synonyms/private`, `synonyms/public` | synonyms |
| `jobs` | scheduler jobs |
| `tests/packages` | utPLSQL test packages |
| `ddl`, `dml` | everything that fits nowhere else: grants, data changes. See the next table |
| `.hooks` | scripts that run before or after the schema's own files, see [Hooks](#hooks) |

`ddl` (changes to objects) and `dml` (changes to data) are divided by the kind of deployment:

| Folder | Runs in an init | Runs in a patch |
|---|---|---|
| `ddl/base`, `dml/base` | yes | yes, when the file changed. The scripts must be able to run again |
| `ddl/init`, `dml/init` | yes | no |
| `ddl/patch/pre`, `dml/patch/pre` | no | yes, before all other objects |
| `ddl/patch/post`, `dml/patch/post` | no | yes, near the end |
| `ddl/patch/pre_${branch}`, `dml/patch/pre_${branch}` | no | yes, but only in patches built on that branch |

!!! warning "End PL/SQL with a slash"

    Every file is run as a script by SQL*Plus or SQLcl. A package, trigger or anonymous block needs a line with a single `/` at its end.

### Changing a table { #changing-a-table }

You change a table in **two** files: once for databases that get the table for the first time, and once for databases that already have it.

The first file is the `create table` script. It always shows the current state:

```sql
-- db/demo/tables/employees.sql
create table employees (
  emp_id        number not null,
  emp_name      varchar2(250 char) not null,
  emp_birthday  date                        -- new column
);
```

The second one is an `alter table` script with the same name plus a number:

```sql
-- db/demo/tables/tables_ddl/employees.1.sql
alter table employees add (
  emp_birthday  date
);
```

dbFlow picks the right one:

| Deployment | Runs |
|---|---|
| Init | `employees.sql` |
| Patch, the table is new in this patch | `employees.sql` |
| Patch, the table was already there | `employees.1.sql` |

Always write both files. Without the `alter table` script, the patch runs `employees.sql` again and stops, because the table already exists.

**More than one change:** number the scripts, `employees.1.sql`, `employees.2.sql`. They run sorted as text, not as numbers, so `employees.10.sql` runs **before** `employees.2.sql`. If you expect more than nine scripts, start with two digits: `employees.01.sql`. Do not rename scripts that are already released. A renamed file counts as changed and runs again with the next patch.

### Installation sequence { #installation-sequence }

The folders run in a fixed order, so that tables exist before their indexes, and primary keys before the foreign keys that need them.

- Schemas run one after the other. In `MULTI` the order is data, logic, application. In `FLEX` it is the alphabetical order of the folders, so you can put numbers in front: `1_data`, `2_logic`.
- Files in a folder run in alphabetical order. That means byte order, the same on every machine: digits, then uppercase letters, then `_`, then lowercase letters ([ADR 0003](adr/0003-deterministic-sort-order.md)). Schema folders and REST folders are sorted without regard to case.
- In `sources/packages` and `sources/types`, all specifications run before the bodies.

#### init
> An **==init==** deployment applies the folders of a schema in this order:

1. `.hooks/pre`
2. `.hooks/pre/init`
3. `ddl/init/pre`
4. `sequences`
5. `tables`
6. `indexes/primaries`
7. `indexes/uniques`
8. `indexes/defaults`
9. `constraints/primaries`
10. `constraints/uniques`
11. `constraints/foreigns`
12. `constraints/checks`
13. `contexts`
14. `policies`
15. `sources/types`
16. `sources/packages`
17. `sources/functions`
18. `sources/procedures`
19. `views`
20. `mviews`
21. `sources/triggers`
22. `tests/packages`
23. `synonyms/private`
24. `synonyms/public`
25. `ddl`
26. `ddl/base`
27. `ddl/init`
28. `dml`
29. `dml/base`
30. `dml/init`
31. `jobs`
32. `.hooks/post`

The files in `ddl/patch`, `dml/patch` and `tables/tables_ddl` are not part of an init deployment.

#### patch
> A **==patch==** deployment applies the changed files of these folders in this order:

1. `.hooks/pre`
2. `.hooks/pre/patch`
3. `ddl/patch/pre_${branch}`
4. `dml/patch/pre_${branch}`
5. `ddl/patch/pre`
6. `dml/patch/pre`
7. `sequences`
8. `tables`
9. `tables/tables_ddl/${branch}`
10. `tables/tables_ddl`
11. `indexes/primaries`
12. `indexes/uniques`
13. `indexes/defaults`
14. `constraints/primaries`
15. `constraints/uniques`
16. `constraints/foreigns`
17. `constraints/checks`
18. `contexts`
19. `policies`
20. `sources/types`
21. `sources/packages`
22. `sources/functions`
23. `sources/procedures`
24. `views`
25. `mviews`
26. `sources/triggers`
27. `tests/packages`
28. `synonyms/private`
29. `synonyms/public`
30. `ddl`
31. `ddl/base`
32. `ddl/patch/post`
33. `dml`
34. `dml/base`
35. `dml/patch/post`
36. `jobs`
37. `.hooks/post`

`${branch}` is the branch the patch is built on. Because each branch belongs to a stage, files in these folders run on that stage only.

The files in `ddl/init` and `dml/init` are not part of a patch.

### Hooks { #hooks }

A hook is a script that runs before (`pre`) or after (`post`) a deployment or a part of it, whether it changed or not. Use hooks for work that belongs to every deployment, such as generating table APIs, granting rights or compiling a schema.

The [hooks tutorial](tutorial-hooks.md) builds three of them.

**A minimal example:** this file runs at the end of every deployment, in the schema `demo`:

```sql
-- .hooks/post/010_demo_say_hello.sql
prompt deployment is done
```

**Where a hook runs** depends on its folder:

| Folder | Runs |
|---|---|
| `.hooks/pre`, `.hooks/post` | at the start and at the end of the deployment |
| `db/.hooks/pre`, `db/.hooks/post` | before the first and after the last schema |
| `db/<schema>/.hooks/pre`, `db/<schema>/.hooks/post` | before and after the files of this schema |
| `db/<schema>/.hooks/pre/<folder>`, `db/<schema>/.hooks/post/<folder>` | before and after the files of one folder, such as `sources/packages` |

**Only for init or only for patch:** put the file into a subfolder `init` or `patch`. This works in `.hooks/pre`, `.hooks/post`, `db/.hooks/pre`, `db/.hooks/post` and `db/<schema>/.hooks/pre`, but not in a schema's `.hooks/post`.

!!! warning "Name the schema in the file name"

    dbFlow finds the schema of a hook in `.hooks` or `db/.hooks` by the file name. The name must contain the name of the schema, as in `010_demo_say_hello.sql`. A file without one is not run.

```
├─ .hooks
│  ├─ pre
│  │  ├─ 01_schema_a_in_every_mode.sql
│  │  └─ patch
│  │     └─ 01_schema_a_only_in_a_patch.sql
│  └─ post
│     └─ 01_schema_b_in_every_mode.sql
└─ db
   ├─ .hooks
   │  ├─ pre
   │  └─ post
   ├─ schema_a
   └─ schema_b
      └─ .hooks
         ├─ pre
         │  ├─ init
         │  └─ patch
         └─ post
            └─ sources
               └─ packages
                  └─ after_the_packages.sql
```

Your own variables can be used in the hooks in `.hooks` and `db/.hooks`, see [Variables in hooks](features.md#usage-of-environment-variables).

#### Each-Table-Hook { #each-table-hook }

A schema hook whose name ends in `.tables.sql` is called once **for each table**: for every table in an init, and for the changed tables in a patch. It gets three parameters:

1. the version, such as `1.0.1`
2. the mode, `init` or `patch`
3. the file name of the table, such as `employees.sql`

!!! tip

    - Clear the variables at the end of the script yourself.
    - Write the script so that it handles all tables when it is called without parameters. Then you can also run it by hand.

??? example "Example: `db/example_schema/.hooks/post/010_ge_example_output.tables.sql`"

    ```sql
    set define '^'
    set concat on
    set concat .
    set verify off
    set serveroutput on
    set linesize 2000
    set wrap off
    set trimspool on
    set termout off

    COLUMN 1 NEW_VALUE 1
    COLUMN 2 NEW_VALUE 2
    COLUMN 3 NEW_VALUE 3

    select '' "1" from dual where rownum = 0;
    select '' "2" from dual where rownum = 0;
    select '' "3" from dual where rownum = 0;

    define _PARAMETER_01 = ^1 "0.0.0"
    define _PARAMETER_02 = ^2 "undefined"
    define _PARAMETER_03 = ^3 "ALL_TABLES"

    define VERSION    = ^_PARAMETER_01
    define MODE       = ^_PARAMETER_02
    define ALL_TABLES = ^_PARAMETER_03

    set termout on
    set timing on;
    --
    -- place your api logic here

    prompt Example output for ^ALL_TABLES in version: ^VERSION and mode: ^MODE

    -- end api logic
    --
    Rem undefine all

    undefine 1;
    undefine 2;
    undefine 3;

    undefine _PARAMETER_01;
    undefine _PARAMETER_02;
    undefine _PARAMETER_03;

    undefine VERSION;
    undefine MODE;
    undefine ALL_TABLES;


    ```

### APEX applications { #apex-applications }

Applications are stored as split exports, one folder per application. A patch contains only the changed files of an application.

```
apex
├─ f1000
│  ├─ application
│  └─ install.sql
└─ f2000
```

In `SINGLE` and `MULTI`, the workspace comes from `build.env`, and the application schema is the parsing schema. In `FLEX`, the folders name both:

```
apex
├─ schema_a
│  └─ workspace_x
│     └─ f1000
└─ schema_b
   └─ workspace_y
      └─ f2000
```

You can change the workspace, schema and application id for each instance, see [APEX import targets](deployment.md#apex-import-targets).

### REST modules { #rest-modules }

ORDS modules are stored below `rest`:

```
rest
├─ access
│  ├─ roles
│  ├─ privileges
│  └─ mapping
└─ modules
   ├─ module_name_a
   │  └─ module_name_a.module.sql
   └─ module_name_b
      ├─ module_name_b.module.sql
      └─ module_name_b.module.condition.sql
```

They run in this order: `access/roles`, `access/privileges`, `access/mapping`, `modules`. Inside a folder the order is alphabetical.

**Conditions:** a file with the same name plus `.condition.sql` decides whether the module is installed. It contains a PL/SQL expression that returns true or false, and dbFlow puts it into an `if`. The module file itself must then **not** end with a `/`.

## Depot { #depot }

The depot is the folder where `build.sh` puts finished artifacts and where `apply.sh` gets them. It has one subfolder per branch:

```
_depot
├─ test
│  └─ patch_1.1.0.tar.gz
└─ master
   ├─ init_1.0.0.tar.gz
   └─ patch_1.1.0.tar.gz
```

![Artifacts go from the branches into the depot and from there to the instances](images/depot_and_flow.svg)

An **instance directory** is a folder for one target database. It holds its own `apply.env`, dbFlow and the logs, but no source code. We recommend one per database. The machine that deploys then needs access to the depot, but not to your development repository. If the depot is a Git repository of its own, `build.sh` commits and pushes each artifact to it.

## Logging { #logging }

After each deployment, the logs and the installed files are moved to the folder in `LOG_PATH` (from `apply.env`), into `success/<version>` or `failure/<version>`. Every deployment also adds a line to `version.md`. Keep the logs in the instance directory, then you see its whole history in one place.

## The big picture { #big-picture }

![The complete process from the development branch to the target databases](images/complete_process.svg)
