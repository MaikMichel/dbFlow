# The Concept

**dbFlow** is based on 4 core topics. These topics are encountered again and again during the work with **dbFlow**. One is the adaptation of the git flow related to the work with database changes, the 2 phase deployment, smartFS, which reflects the directory structure and last but not least the depot, a kind of artifactory.

## Git Flow to DB

**dbFlow** is a deployment framework to deploy Oracle based projects / applications. **dbFlow** is roughly based on the so called Git Flow. This flow describes how releases of an application are delivered from the main development branch to the master branch, production. The following figure outlines this flow.

### Git Flow in short


![](images/gitflow_01.png)

Development mainly takes place on the develop branch. Features that are not included in the next release are developed in so-called feature branches. If a release has to be built from the current development state, the develop branch is merged into the release branch. This represents at the same time a so-called distribution boundary. This means that development can continue on the development branch and does not have to wait for the actual release. The release is first merged into the next higher branch. In our case this is the test branch. If an error is found here, it is fixed in the release branch and merged back to test. These changes also flow back into the development branch later. If the tests on the test stage are successful, the next branch is merged and the release is tested accordingly. This continues until the respective release has reached the master branch and therefore has reached production.

### Reflect DB changes

**dbFlow** supports the developers and release managers by building an artifact corresponding to the delta of 2 commits. Meaning the changed files, which can be applied to the respective database instance. So whenever you build a patch, you can refer to two commits as start and endpoint of a patch. Those commits can consist of state before and after merging ( HEAD, ORIG_HEAD), commit hashes or tags.

![](images/gitflow_02.png)

For each target branch a separate database or database container is expected. The artifacts that **dbFlow** generates can then be installed into the databases/containers.


## 2 Phase deployment

**dbFlow** can generate two types of artifacts, which can be applied to the databases. On the one hand this is a so-called **==INIT==**ial deployment, which builds the schemas from scratch and expects them to be empty, and on the other hand a **==PATCH==** deployment, which requires the corresponding previous version of a deployment on the database.


!!! info

    Usually, the **==init==**ial deployment is only installed **ONCE** on a production system. After that, only **==patch==** versions are applied.

    An init deployment does not drop anything by itself. It clears the schemas first only when `CLEAR_SCHEMA_ON_INIT=YES` is set for the instance (see [Schema clearing](deployment.md#schema-clearing)).

The advantage of this two-phase approach is that a version of an application can always be built directly and thus forms the basis of a subsequent patch. For example, one can build the **==init==**ial version of a predecessor and install the current state as a **==patch==** on top of it. This procedure forms the basis of flawless releases.

![](images/nightly_builds.png)


With this approach it is easy to map the concept of NighlyBuilds with Jenkins or similar CI/CD tools. To test whether a release can be applied to Prod/Master, it is sufficient to create an initial release of Master and apply it to a test database. Afterwards, the patch, in other words the delta to the development branch, is applied.

!!! warning "Important"

    - In **==INIT==** mode, all files from all directories except those named with *patch* are applied.
    - In **==PATCH==** mode only the changed files are applied.

    > Files directly inside the ***.hooks/pre*** and ***.hooks/post*** folders are executed in both modes (see [Hooks](#hooks))

## SmartFS

> SmartFolderStructure

To support this concept, a **dbFlow** project must have a certain directory structure. **dbFlow** expects the following directories at the root level of the project itself.

| Folder          | Description
| --------------- | ---------------------------------------------------
| **apex**        | All APEX application will be stored in this folder
| **db**          | This folder contains the required database schemas and their objects.
| **rest**        | Here the REST services / modules are stored
| **reports**     | binary files for templating purpose
| [**static**]    | opt. (managed by **dbFlux**) => In this folder the files are stored, which you upload later <br/>with the upload command to the static files of the respective application.
| [**plugin**]    | opt. (managed by **dbFlux**) => In this folder the files are stored, which you upload later <br/>with the upload command to the static files of the respective plugin.


### Project modes { #project-types }

This structure is the same in every project mode. **dbFlow** knows three project modes: `SINGLE`, `MULTI` and `FLEX`. The mode is stored as `PROJECT_MODE` in `build.env`.


![](images/doc_project_modes.png)

| Project mode | Schemas | Folders under `db/` | Connection |
|---|---|---|---|
| `SINGLE` | one schema | one folder. Its name is only a label | directly as `DB_APP_USER`, the schema itself |
| `MULTI` | three schemas in a three layer model: data, business logic, application | `<project>_data`, `<project>_logic`, `<project>_app` | `DB_APP_USER` is a proxy user that connects through to each schema |
| `FLEX` | any number of schemas, which you choose yourself | one folder per schema, named like the schema | the same proxy connection as `MULTI` |

APEX applications and REST modules belong to the application schema in `SINGLE` and `MULTI`, and the workspace is stored in `build.env`. In `FLEX`, the folders name both: applications are stored in a workspace folder inside a schema folder, and so are static files. REST modules are stored in a schema folder.


### Schema Folders

Each schemafolder inside **db** folder except `_setup` is build with the same structur.

| <div style="width:150px">Folder</div>| Description
|-------------------|---------------------------------------
| db                |
| *_setup*       | This folder contains the required objects your application depends on. <br/>All scripts inside are called by the preferred admin account you configured (sys, admin, ...)
| .. schema         |
| .... constraints  | Constraints are stored here and subdivided according to their type
| ...... checks     | Check Constraints
| ...... foreigns   | Foreign Keys
| ...... primaries  | Primary Keys
| ...... uniques    | Unique Keys
| .... contexts     | Sys_Contexts when needed
| .... ddl          | DDL Scripts for deployment subddivided on deployment mode
| ...... init       | Init scripts are executed only for the first installation (init).
| ...... patch      | Patch scripts are executed only in the update case (patch) <br/>and are divided into scripts that are executed at the beginning <br/>or at the end of the respective update.
| ........ post     |
| ........ pre      |
| .... dml          | DML Scripts for deployment subddivided on deployment mode
| ...... base       | Base scripts are always executed, no matter in what mode the deployment is used (first install - init) <br/>or (update - patch). Therefore they must be restartable.
| ...... init       | Init scripts are executed only for the first installation (init).
| ...... patch      | Patch scripts are executed only in the update case (patch) and are<br/> divided into scripts that are executed at the beginning <br/>or at the end of the respective update.
| ........ post     |
| ........ pre      |
| .... indexes      | Indexes are stored here and subdivided according to their type
| ...... defaults   | Non uniqe indexes
| ...... primaries  | Unique Indexes based in primary key columns
| ...... uniques    | Unique Indexes
| .... jobs         | Jobs, Scheduler scripts goes here
| .... policies     | Policies
| .... sequences    | Sequences must be scripted in a restartable manner
| .... synonyms     | 
| ...... private    | Private Synonyms
| ...... public     | Public Synonyms
| .... sources      | All PL/SQL Code is stored in respective subfolders
| ...... functions  |
| ...... packages   | Extension for package specification is pks and extension pkb <br/>is used for body
| ...... procedures |
| ...... triggers   |
| ...... types      |
| .... views        | Views goes here
| .... tables       | Here are all create table scripts stored
| ...... tables_ddl | All table alter or modification scripts named <br/>with tablename.num.sql goes here
| .....tests        | Unittests
| ...... packages   | Packages containing utPLSQL Unittests


All files must be stored as executable SQL scripts. dbFlow uses SQLPlus or SQLcl to execute these scripts.

!!! Warning

    Don't forget the trailing slashes in PLSQL files

### Installation Sequence

The file structure has several purposes. On the one hand, these directories represent a fixed point in time during deployment, i.e. they reflect the order of execution. For example, tables are applied before the indexes and the constraints. Primary key constraints are applied before foreign key constraints, and so on.


In addition, the division of the table directory into tables and tables_ddl represents a kind of toggle. In case of an **==init==**ial delivery only the scripts from the table directory are executed. If it is a **==patch==** delivery, the script from the table directory will not be executed if files with the same root name exist in the tables_ddl directory.

For example, if the table employees changes, the file is updated accordingly with the actual create-table statement. In addition, a matching alter-table script with the same base name is stored in the tables_ddl directory.


```sql
// employees.sql
create table employees (
  emp_id        number not null,
  emp_name      varchar2(250 char) not null,
  emp_birthday  date                        -- new column
);
```
```sql
// employees.1.sql
alter table employees add (
  emp_birthday  date                        -- new column
);
```


| files                 | content                |
| --------------------- | ---------------------- |
| tables                |                        |
| - table_ddl           |                        |
| - - employees.1.sql   | alter table add (..);  |
| - employees.sql       | create table (..);     |

When a table needs more than one change script, number them: `employees.1.sql`, `employees.2.sql`, and so on. They run in the order their names sort, and names sort as text (byte order, `LC_COLLATE=C`, see ADR 0003), not as numbers: `employees.10.sql` runs **before** `employees.2.sql`. So pad the numbers with zeros once a table gets more than nine scripts: `employees.01.sql` … `employees.10.sql`. Pad from the start when you expect that many, because renaming a script that is already released makes it a changed file in the next patch, which runs it again.


!!! Important

    - **Changes** to tables are always made **2 times**. Once for a new installation (**==init==**) and once for an update (**==patch==**).
    - Table scripts **==have to==** only contain the pure tables and comments. Constraints and indexes must be stored in the appropriate directories.
    - Files from the table directory are executed if it is a new installation (**==init==**) or if the table is to be newly created in this update (**==patch==**) or the table file is marked new in the target branch by git (*New in Version 3*).
    - Within the directories the files to be imported are sorted alphabetically, inside packages or types all files are sorted alphabetically too but grouped in chunk specs, bodies, sql-files directory.
    - Alphabetically means byte order (`LC_COLLATE=C`), the same on every machine: digits before uppercase letters, uppercase letters before `_`, `_` before lowercase letters. Schema folders and REST folders are sorted ignoring case (`sort -f`, letters compared as uppercase), so there `_` comes after all letters (*New in Version 4*).


This is the order inside each schema folder. A folder that does not exist is skipped.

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

### Hooks

On each level of the main directories there are so called `.hooks` folders. You can find them in the root directory, in the db folder and in the schema folders. The `.hooks` folders are always divided into the subfolders `pre` and `post`. During the deployment process the scripts there will be executed in alphabetically order. These type of folders are meant to hold scripts which won't change too much during lifecycle of your product. For example you could place some kind of generator script inside here (Gen TableAPI, ...).

!!! Note

    Hookscripts outside the respective db schema folders **must** contain the corresponding target schema in the name.

```
├─ .hooks
│  ├─ pre
│  │  ├─ init
│  │  ├─ patch
│  │  │  └─ 01_schema_a_do_something_in_patch_mode.sql
│  │  ├─ 01_schema_a_do_something.sql
│  │  └─ 02_schema_a_do_something.sql
│  └─ post
│     ├─ 01_schema_c_do_something.sql
│     ├─ 02_schema_b_do_something.sql
│     └─ 03_schema_b_do_something.sql
├─ apex
├─ db
│  ├─ .hooks
│  │  ├─ pre
│  │  │  ├─ init
│  │  │  └─ patch
│  │  └─ post
│  │     ├─ init
│  │     └─ patch
│  ├─ schema_a
│  └─ schema_b
│     ├─ .hooks
│     │  ├─ pre
│     │  │  ├─ init
│     │  │  └─ patch
│     │  └─ post
│     └─ ...
├─ rest
├─ static

```


The subfolders `init` and `patch` hold hooks for one mode only. In a schema folder they exist below `pre`, not below `post`.

To execute a hook on a specific object type, you can add this structure to the corresponding directory within the schema hook. In this case you cannot differentiate between the two modes.

```
├─ db
│  └─ schema_a
│     ├─ .hooks
│     │  ├─ pre
│     │  └─ post
│     │     └─ sources
│     │        └─ packages
│     │           └─ call_me_after_packages_applied.sql
│     └─ sources
│        └─ packages
│           ├─ my_package.pks
│           └─ my_package.pkb
```

#### Each-Table-Hook
Since version 2.1.0 there is the option to provide schema hooks with the suffix `.tables.sql`. dbFlow will then call this script for all tables in init mode or only for the changed tables in patch mode. In these cases the respective script is called with 3 parameters.

1. Version - Name of the version during install > `1.0.1`
2. Mode    - One of known modes > `init` | `patch`
3. Table   - Name of the table with sql as extension > `employees.sql`


!!! tip

    - You have to clear the used SQLplus/SQLcl variables yourself.
    - I recommend to write the script in a way that it handles all tables when called without parameters. So you could handle an array of tables in the script that, if the parameter with the table name is set accordingly, handles only one table, otherwise all.


*Example each-table-hook script `db/example_schema/.hooks/post/010_ge_example_output.tables.sql`:*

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


### APEX Applications

Applications are stored in the apex directory. The applications will be expected in splitted form. For each application there is a corresponding folder containing the respective files (standard APEX export). For a deployment only the appropriate changes are included. A configuration option can be used here, in order to include all files into the deployment.

```
├─ apex
│  └─ f1000
│  │  ├─ application
│  │  └─ install.sql
│  └─ f2000
```

In `SINGLE` and `MULTI`, the workspace is stored in `build.env`, and the target schema is always the application schema. In `FLEX`, the directory tree itself holds this information.

```
├─ apex
│  └─ schema_a
│  │  └─ workspace_x
│  │     └─ f1000
│  └─ schema_b
│     └─ workspace_y
│        └─ f2000

```

### REST Modules

If you use REST modules in your project, they are placed in the rest folder. Here dbFlow also expects a certain directory structure. This has a direct influence on the order of execution during the deployment.

```
├─ rest
│  ├─ access
│  │  ├─ roles
│  │  ├─ privileges
│  │  └─ mapping
│  └─ modules
│     ├─ module_name_a
│     │  └─ module_name_a.module.sql
│     └─ module_name_b
│        ├─ module_name_b.module.sql
│        └─ module_name_b.condition.sql
```

Files are imported into these folders in the following order.

1. access/roles
2. access/privileges
3. access/mapping
4. modules

Within the folders the order is alphabetical. If dbFLow finds a module file with the same file base and the extension *.condition.sql, this condition will be included in the install script.

!!! Warning "Important"

    In the Condtion file a PLSQL expression is expected which returns a boolean value. Later this expression becomes part of an IF condition. In order to work that way the module file itself has to **exclude** then trailing slash on the last line!



## Depot

When you create a deployment, whether **==INIT==** or **==PATCH==**, the deployment artifact is stored in a so-called depot. From this depot, a CI/CD tool, for example, can later fetch the artifact and install it on the target instance. Within the depot directory, the individual deployments are stored in subdirectories that correspond to the Git branch from which they were created.


![](images/depot_and_flow.png)

I recommend to use a separate repository or directory for each stage DB. This has the advantage that the corresponding directories serve their purpose even without Git and possibly access to the development repository. Theoretically, the repository can also be "doubled" to have a target directory at home and a source directory at the customer.


## Logging

After a successful installation, all logs and temporary created artifacs, are placed in a log folder. Errors during the deployment lead to an abort and are stored in the failures subfolder. The location of the log folder itself is configured in apply.env using the var `LOG_PATH` .

> We recommend using the actual instance folder to log to, to ensure greater transparency.

## Big Picture

![](images/comlete_process.png)

