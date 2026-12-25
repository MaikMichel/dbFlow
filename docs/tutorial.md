# Tutorials { #intro }

Each tutorial shows one main feature with a small todo application. The first one sets it up. It takes the longest, and the others start from its result.

| Tutorial | You learn how to | You also need |
|---|---|---|
| [1. First project](tutorial-first-project.md) | create a project, install it, and deploy a first version to a second database | |
| [2. Changing a table](tutorial-patch.md) | ship a changed table, package and application as a patch | |
| [3. Releasing through the stages](tutorial-release.md) | let `release.sh` merge, build and tag | |
| [4. Hooks](tutorial-hooks.md) | run your own scripts with every deployment | |
| [5. Changelog and release notes](tutorial-changelog.md) | tell users what changed, from your commit messages and your own texts | |
| [6. REST mode](tutorial-rest.md) | deploy over HTTPS to a hosted workspace such as oracleapex.com | an APEX workspace, `curl`, `jq`, `zip` |
| [7. CI pipeline](tutorial-ci.md) | deploy from GitHub Actions when you push a tag | a GitHub repository and a runner |
| [8. Coding agents and exec-sql.sh](tutorial-agents.md) | run single statements, and let an agent work in the project | Claude Code or Codex |

After the first tutorial, you can do the others in any order. Each one uses its own version number, so do not wonder about gaps. dbFlow compares commits, not version numbers.

## What you need { #prerequisites }

- **Two Oracle databases with APEX**, one for development and one that plays production. Two pluggable databases in one container are fine.
- **An admin user** on both, such as `sys`, to create the schema and the workspace.
- **bash**, **Git**, **curl**, and **SQL*Plus** or **SQLcl** on your machine. On macOS and Linux also **rsync**, see [Requirements](setup.md#requirements).

The tutorials use these connections. Replace them with yours:

| | Development | Production |
|---|---|---|
| Connection | `localhost:1521/freepdb1` | `localhost:1521/freepdb2` |

!!! tip "No databases at hand?"

    [dockAPEX](https://github.com/MaikMichel/dockAPEX) builds an environment with databases and APEX in Docker for you.

## The folders { #folders }

This is what you have after the first tutorial:

```
todos
├─ sources            the project, a Git repository. You work here
├─ _depot             the finished artifacts
│  ├─ develop
│  └─ master
└─ instances
   └─ prod            the instance directory of the production database
```

??? info "Where is the old tutorial?"

    <span id="01-configuration"></span><span id="02-setup-dbflow"></span><span id="review-folders"></span><span id="03-install-project-definition-setup-to-database"></span><span id="04-implement-the-first-version-of-our-todo-app"></span><span id="download-and-unpack-files-of-version-1"></span><span id="install-application"></span><span id="deploy-application"></span><span id="05-prepare-target-instance"></span><span id="copy-configuration"></span><span id="edit-tns"></span><span id="edit-stage"></span><span id="edit-depot"></span><span id="install-project-definition-setup-to-target-database"></span><span id="06-install-first-version-to-target-instance"></span>Steps 01 to 06 are now [First project](tutorial-first-project.md).

    <span id="07-implement-the-next-version-of-our-todo-app"></span><span id="download-and-unpack-files-of-version-2"></span><span id="install-changes-to-development-environment"></span><span id="install-changes-to-production-environment"></span>Step 07 is now [Changing a table](tutorial-patch.md).
