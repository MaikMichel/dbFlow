# 1. First project { #first-project }

**Goal:** the todo application runs in your development database, and you deploy the same version to a second database, the production.

**You need:** the two databases and tools from the [overview](tutorial.md#prerequisites).

## 1. Create the folders

```bash
mkdir todos && cd todos
mkdir -p _depot instances/prod sources
cd sources
```

## 2. Get dbFlow

The install script creates a Git repository and adds dbFlow as a submodule in the folder `.dbFlow`:

```bash
curl -sS https://raw.githubusercontent.com/MaikMichel/dbFlow/master/install.sh | bash
```

Commit it, and create the branch you will work on. `master` will stand for production, `develop` for development:

```bash
git add .
git commit -m "dbFlow added as submodule"
git branch -M master
git checkout -b develop
```

When you deploy to your own database, dbFlow writes logs into the project. Tell Git to ignore them here:

```bash
printf '_logs/\nversion.md\nrelease.log\n' >> .git/info/exclude
```

## 3. Generate the project

```bash
.dbFlow/setup.sh --generate todo
```

Answer these questions, and press Enter for all others:

| Question | Answer |
|---|---|
| Which dbFlow project mode do you want to use? | `S` |
| Enter database connections | `localhost:1521/freepdb1`, or your own |
| Enter password for sys | the password of your admin user |
| Enter password for user todo | a new password |
| Enter path to depot | `../_depot` |
| Do you wish to generate and install default tooling? | `N` |

You now have the project folders, the settings of the project in `build.env`, and the connection to your database in `apply.env`. Git ignores `apply.env`, because it contains passwords.

[All questions](setup.md#generate-project) · [All folders](concept.md#smartfs)

## 4. Create the schema and the workspace

The wizard has written scripts for both to `db/_setup`. Run them:

```bash
.dbFlow/setup.sh --install
```

The output ends with `Installation done`. If the schema or the workspace already exists, dbFlow stops and changes nothing.

Commit the project:

```bash
git add .
git commit -m "Project created"
```

## 5. Add the application

Download version 1 of the demo application, and unpack its files into the project:

```bash
curl -o release_1.tar.gz -L https://github.com/MaikMichel/dbFlow-demo-todoapp/archive/refs/tags/1.0.0.tar.gz
tar -xzf release_1.tar.gz --directory="apex" "dbFlow-demo-todoapp-1.0.0/apex" --strip-components=2
tar -xzf release_1.tar.gz --directory="db/todo" "dbFlow-demo-todoapp-1.0.0/db/todo" --strip-components=3
rm release_1.tar.gz
```

Every file is in the folder of its type:

```
apex/f108                                            the APEX application
db/todo/tables/tasks.sql                             the table
db/todo/indexes/primaries/tasks_tsk_id_pk.sql
db/todo/constraints/primaries/tasks_tsk_id_pk.sql
db/todo/constraints/checks/tasks_tsk_done_yn_cc.sql
db/todo/sources/packages/apx_tasks_util.pks          the package with the logic
db/todo/sources/packages/apx_tasks_util.pkb
db/todo/sources/triggers/tasks_biu.sql
```

```bash
git add .
git commit -m "Version 1 of the todo app"
```

## 6. Install it in development

Build an init release, which contains all files, and apply it right away:

```bash
.dbFlow/build.sh --init --version 1.0.0 --apply
```

dbFlow asks whether you want to proceed. Answer `y`. At the end you see:

```
init 1.0.0 moved to .../sources/_logs/success/1.0.0
Done with success
```

Open APEX and log in to the workspace `todo` with the user `wsadmin` and the password `wsadmin`. You have to choose a new password. Then run the application:

![The todo application](images/tutorial/todo-app.png)

## 7. Build the release for production

A release for production is built on the branch `master`:

```bash
git checkout master
git merge develop
.dbFlow/build.sh --init --version 1.0.0
```

On `master`, dbFlow asks whether it should commit, tag and push the version. Answer `N`. The artifact is now in the depot, in a folder with the name of the branch:

```
_depot
├── develop
│   └── init_1.0.0.tar.gz
└── master
    └── init_1.0.0.tar.gz
```

Go back to your working branch:

```bash
git checkout develop
```

## 8. Prepare the production instance

Copy the setup into the instance directory:

```bash
.dbFlow/setup.sh --copyto "../instances/prod"
cd ../instances/prod
```

`apply.env` was copied too, so it still points to your **development** database. Change these three lines:

```bash title="apply.env"
DB_TNS=localhost:1521/freepdb2
STAGE=master
DEPOT_PATH=../../_depot
```

`STAGE` is the folder in the depot. If the passwords are different on this database, empty `DB_APP_PWD` and `DB_ADMIN_PWD`. dbFlow then asks for them.

Now create the schema and the workspace here too:

```bash
.dbFlow/setup.sh --install
```

## 9. Deploy to production

```bash
.dbFlow/apply.sh --init --version 1.0.0
```

Answer `y` again. The todo application now runs in both databases.

```bash
cat version.md
```

```
| V1.0.0     | 2026-12-25 15:26:14 | me          |  success
```

## What happened

- You built **the same release twice**, once per branch. Each branch has its own folder in the depot and its own database.
- The production instance got only the artifact. It has no access to your sources.
- An init release expects an empty schema. From now on, production gets only patches.

**Next:** [Changing a table](tutorial-patch.md)

**More about this:** [Concept](concept.md) · [Setup](setup.md) · [How to deploy](deployment.md)
