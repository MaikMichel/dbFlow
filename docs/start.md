# Get started with dbFlow { #get-started-with-dbflow }

**dbFlow** builds and deploys Oracle database and APEX projects from a Git repository. You keep every table, package and application as a file. dbFlow finds out what changed between two versions, packs it into one file (the **artifact**) and runs it on the target database in the right order.

```mermaid
flowchart LR
  A[Git repository] -->|build.sh| B[Artifact in the depot]
  B -->|apply.sh| C[(Test database)]
  B -->|apply.sh| D[(Production database)]
```

## Which way is yours?

| I develop | I run deployments |
|---|---|
| Install dbFlow and create a project: the steps below | Understand [how a release travels](concept.md#git-flow-to-db) and what the [depot](concept.md#depot) is |
| Learn [where which file goes](concept.md#smartfs) | [Build and apply](deployment.md) releases |
| Do the [first tutorial](tutorial-first-project.md) with the todo app, then [change a table](tutorial-patch.md) | Release [through the stages](tutorial-release.md), or from a [CI pipeline](tutorial-ci.md) |
| Use [hooks](tutorial-hooks.md), [changelogs](tutorial-changelog.md) and [coding agents](tutorial-agents.md) | Deploy over HTTPS with [REST mode](tutorial-rest.md), without SQL*Net |
| Look up a [question of the wizard](setup.md#generate-project) | Look up a [variable](configuration.md) |

Coming from an older version? Read [Upgrading to 4.0.0](migrating.md#upgrading-to-400) first.

## Prerequisites { #prerequisite }

- **bash**. On Windows, Git Bash is enough.
- **Git**.
- **SQL*Plus** or **SQLcl** (its command is `sql`).
- A database you can reach as `sys` or another admin user, with APEX installed if you want to deploy applications.

Some features need a few more tools. They are listed under [Requirements](setup.md#requirements).

## Get dbFlow { #get-dbflow }

dbFlow lives in your project as a Git submodule in the folder `.dbFlow`.

### 1. Create a Git repository { #1-create-a-git-repositoy }

```bash
mkdir demo && cd demo
git init
git checkout -b develop
```

The branch is called `develop`, because that is the stage the wizard suggests for your own database.

### 2. Add dbFlow as a submodule { #2-add-dbflow-as-dbflow-submodule-to-your-project }

```bash
git submodule add https://github.com/MaikMichel/dbFlow.git .dbFlow
```

## Generate a project { #generate-a-dbflow-project }

### 3. Run the wizard { #3-run-setup-to-generate-a-project }

```bash
.dbFlow/setup.sh --generate demo
```

### 4. Answer the questions { #4-answer-some-question-based-on-your-requirements }

Press Enter to accept the default in brackets. For a first try, answer `S` (one schema) to the question about the project mode. Every question is explained under [Generate a project](setup.md#generate-project).

You now have:

- the project folders, see [SmartFS](concept.md#smartfs)
- `build.env` with the settings of the project, and `apply.env` with the connection to your database
- scripts in `db/_setup` that create the schema, the APEX workspace and more

## Install the project { #install-the-project-basement-and-dependencies }

### 5. Review the scripts in `db/_setup` { #5-review-files-generated-for-you-and-make-some-adjustments }

Change them or add your own. If you accepted the default tooling, `db/_setup/features` holds install scripts for Logger, utPLSQL, tePLSQL and tapi. Delete the ones you do not need.

### 6. Run the installation { #6-run-setup-to-install-the-project }

```bash
.dbFlow/setup.sh --install
```

This creates the schema and the workspace in your database.

## Done

Your database and your project folder are ready. Put your first table into `db/demo/tables`, commit everything, and deploy it to your own database:

```bash
.dbFlow/build.sh --init --version 0.1.0 --apply
```

The [tutorials](tutorial.md) show each main feature with a complete application.

For the daily work we recommend VS Code with the extension [dbFlux](https://marketplace.visualstudio.com/items?itemName=MaikMichel.dbflow). It compiles single files into your development database and exports APEX applications into the project folders.
