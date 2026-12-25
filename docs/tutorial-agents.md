# 8. Coding agents and exec-sql.sh { #coding-agents-and-exec-sqlsh }

**Goal:** you run single files and statements with `exec-sql.sh`, and a coding agent such as Claude Code does the same in your project.

**You need:** the result of [First project](tutorial-first-project.md). For the second half, Claude Code or Codex.

All commands run in the folder `sources`:

```bash
cd sources
git checkout develop
```

## 1. Run a statement

```bash
.dbFlow/exec-sql.sh todo "select count(*) from tasks;"
```

The first argument is the folder below `db/`. dbFlow takes the connection and the password from `apply.env`, so you never have to type them.

## 2. Compile a file

```bash
.dbFlow/exec-sql.sh todo db/todo/sources/packages/apx_tasks_util.pkb
```

```
Package body created.
```

If the code has an error, you see `Warning: Package Body created with compilation errors.` Ask for the details:

```bash
.dbFlow/exec-sql.sh todo "select line, text from user_errors where name = 'APX_TASKS_UTIL';"
```

Compilation errors do not change the exit code. An SQL error, such as a wrong column name, does.

## 3. Install the agent skills

A **skill** tells an agent how to do something in your project. dbFlow brings three of them:

```bash
.dbFlow/setup.sh --agents
```

Choose `1` for Claude Code, `2` for Codex and other agents, or `3` for both. For Claude Code, you get:

```
.claude/skills/dbflow-exec-sql     run SQL, compile a file
.claude/skills/dbflow-build        list and build a patch, make a release
.claude/skills/dbflow-apply        deploy to the development database
CLAUDE.md                          a short block that points to the skills
```

Commit them, so that your whole team has them:

```bash
git add .
git commit -m "dbFlow agent skills"
```

## 4. Work with the agent

Start your agent in the folder `sources`, and try requests like these:

> How many open tasks are in the database?

> Add a function `count_open` to the package `apx_tasks_util`. Compile it and show me that it works.

> Which files would be in a patch since the last commit on master?

The agent now uses `exec-sql.sh` and `build.sh --listfiles`, instead of guessing how to connect.

!!! warning "What an agent can do"

    The skills tell the agent to stay on the development database, and to ask before a release. They cannot force it. It can do what the user in `apply.env` can do. So do not keep an `apply.env` for production in the project you let an agent work in.

## What happened

- `exec-sql.sh` uses the same settings as a deployment, for you and for the agent.
- The skills are copies. After an update of dbFlow, run `.dbFlow/setup.sh --agents` again.

**More about this:** [Working with coding agents](features.md#working-with-coding-agents)
