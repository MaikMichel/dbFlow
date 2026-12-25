# Features { #features }

| Feature | Use it when you want to |
|---|---|
| [Changelogs](#generating-changelogs) | get a list of changes from your commit messages |
| [Release notes](#generating-release-notes) | ship texts you wrote yourself with a release |
| [Maintenance page](#switching-off-the-applications) | show users a page of your own during a deployment |
| [MS Teams notification](#ms-teams-notification) | get a message after a deployment |
| [Variables in hooks](#usage-of-environment-variables) | use your own settings in hook scripts |
| [Coding agents](#working-with-coding-agents) | let Claude Code or Codex work in your project |

## Changelogs { #generating-changelogs }

dbFlow can write a changelog from the commit messages of a release. If you like, it also stores it in a table of your database, so that your application can show it. The tutorial [Changelog and release notes](tutorial-changelog.md) shows both step by step.

### Switch it on { #configuration }

Answer `Y` to the question about changelogs in the wizard. That adds these lines to `build.env`:

```bash
CHANGELOG_SCHEMA=demo
INTENT_PREFIXES=( Feat Fix )
INTENT_NAMES=( Features Fixes )
INTENT_ELSE="Others"
TICKET_MATCH="[A-Z]\+-[0-9]\+"
TICKET_URL="https://[your-jira-url]/browse"
```

A commit message that starts with `Feat` then appears under "Features", one that starts with `Fix` under "Fixes", and all others under "Others". A ticket number such as `XYZ-71` becomes a link. [Configuration](configuration.md#buildenv) explains each variable.

### What you get { #example }

```md
# Changelog

## 1.2.3 (2026-12-25)

### Features

* total revenue per customer #XYZ-71 [View](https://jira.example.com/browse/XYZ-71)

### Others

* Add some unit tests
* XYZ-74: aliases in their own table [View](https://jira.example.com/browse/XYZ-74)
```

The file is part of the artifact and is called `changelog_<mode>_<version>.md`.

### Store it in the database { #changelog-in-the-database }

If `reports/changelog/template.sql` exists, `apply.sh` runs it at the end of the deployment in `CHANGELOG_SCHEMA`. The wizard puts a template there. Adapt the part between `START custom code` and `END custom code` to your own table:

```sql
  /***********************************************
    -------     TEMPLATE START            -------
    l_bin         >>> Content as blob of file
    l_file_name   >>> name of the file
                      changelog_init_1.2.3.md
  ************************************************/

  Declare
    l_version varchar2(100);
  Begin
    l_version := substr(l_file_name, instr(l_file_name, '_', 1, 2)+1);
    l_version := substr(l_version, 1, instr(l_version, '.', -1, 1)-1);

    -- START custom code
    begin
      insert into changelogs (chl_version, chl_date, chl_content)
       values (l_version, current_date, l_bin);
    exception
      when dup_val_on_index then
        update changelogs
           set chl_content = l_bin,
               chl_date    = current_date
         where chl_version = l_version;
    end;

    -- END custom code

    dbms_output.put_line(gc_green||' ... Version info uploaded: ' || l_version ||gc_reset);
  End;

  /***********************************************
    -------     TEMPLATE END              -------
  ************************************************/
```

## Release notes { #generating-release-notes }

Release notes are texts you write yourself, as Markdown files in `reports/release_notes`. The file names must start with `release_note_`:

- An init release contains all of them, joined in alphabetical order.
- A patch contains only the ones that changed.

### Example { #example_1 }

You work in sprints and write one file per sprint:

```md
<!-- reports/release_notes/release_note_sprint_2.md -->
## Version 1.3 (23.08.2024)

### Features

- Add function to assign a user to a task

### Fixes

- Fixed error when submitting by doubleclick
```

The patch 1.3.0 then contains only `release_note_sprint_2.md`. An init release also contains `release_note_sprint_1.md`.

### Set it up { #configuration_1 }

1. Create the folder `reports/release_notes`.
2. Put a `template.sql` into it. `apply.sh` runs it with the joined file. This one only prints the name and size. Replace the code between `Begin` and `End`, for example to insert the text into a table:

    ```sql
      /***********************************************
        -------     TEMPLATE START            -------
        l_bin         >>> file content as blob
        l_file_name   >>> filename
      ************************************************/


      Begin
        dbms_output.put_line(gc_green||'File: ' || l_file_name ||gc_reset);
        dbms_output.put_line(gc_green||'Blob: ' || dbms_lob.getlength(l_bin) ||gc_reset);
      End;

      /***********************************************
        -------     TEMPLATE END              -------
      ************************************************/

    ```

3. In `MULTI` and `FLEX`, name the schema in `build.env`: `RELEASENOTES_SCHEMA=todo_app`.

In VS Code, the command `dbFlux: Add REPORT Type` creates the folder and the template for you. The joined file is kept in the log folder of the deployment.

## Maintenance page { #switching-off-the-applications }

During a deployment, dbFlow sets the applications to unavailable, so that nobody works in a half installed release. <span id="rest-modules"></span>REST modules are unpublished for the same time.

Users see the page `.dbFlow/maintence.html`. To show your own, create `apex/maintence.html` in your project. Mind the spelling of the file name.

### Example { #example_2 }

```html
<title>Site Maintenance</title>
<style>
  body { text-align: center; padding: 20px; }
  '||'@'||'media (min-width: 768px){
    body{ padding-top: 200px; }
  }
  h1 { font-size: 50px; }
  body { font: 20px Helvetica, sans-serif; color: #333; }
  article { display: block; text-align: left; max-width: 650px; margin: 0 auto; }
  a { color: #dc8100; text-decoration: none; }
  a:hover { color: #333; text-decoration: none; }
</style>

<article>
    <h1>We&rsquo;ll be back soon!</h1>
    <div>
        <p>Sorry for the inconvenience but we&rsquo;re performing some maintenance at the moment. We&rsquo;ll be back online shortly!</p>
        <p>&mdash; The Team</p>
    </div>
</article>
```

The page is passed on as SQL text. That is why `@media` is written as `'||'@'||'media` here, and why you need HTML entities such as `&rsquo;` instead of a single quote.

## MS Teams notification { #ms-teams-notification }

dbFlow can send a message to a Microsoft Teams channel after each successful deployment. Set the address of the incoming webhook in `apply.env`:

```bash
TEAMS_WEBHOOK_URL=https://url-to-your-incoming-teams-webhook
```

## Variables in hooks { #usage-of-environment-variables }

The [hooks](concept.md#hooks) in `.hooks` and `db/.hooks` can use variables. `VERSION` and `MODE` are always there. For others, list their names in `apply.env`, separated by colons:

```bash
VAR_LIST="STAGE:DEPOT_PATH"
```

In the hook, write a `^` in front of the name:

```sql
prompt * VERSION:    ^VERSION
prompt * MODE:       ^MODE
prompt * STAGE:      ^STAGE
prompt * DEPOT_PATH: ^DEPOT_PATH
```

The output in the log:

```text
* VERSION:    1.2.3
* MODE:       patch
* STAGE:      develop
* DEPOT_PATH: ../_depot
```

This is about your own scripts. How dbFlow takes its settings from the environment is described in [Running in CI](deployment.md#running-in-ci).

## Working with coding agents { #working-with-coding-agents }

Coding agents such as Claude Code or Codex use the same scripts as you. Two things help them: a script for single SQL statements, and instructions called **agent skills**. There is also a [tutorial](tutorial-agents.md).

### exec-sql.sh { #exec-sqlsh }

`exec-sql.sh` runs one file or one statement in a schema. You can use it yourself too:

```bash
.dbFlow/exec-sql.sh demo db/demo/sources/packages/my_package.pkb
.dbFlow/exec-sql.sh demo "select count(*) from my_table;"
```

- The first argument is a folder below `db/`.
- It connects in the same way as `apply.sh`: with the same `apply.env`, passwords and [environment variables](deployment.md#environment-overrides-applyenv).
- The exit code is the one of the SQL client.
- It works over SQL*Net only, not in REST mode.
- Without a terminal it is in [CI mode](deployment.md#ci-mode) and never waits for a password.

### Installing the agent skills { #installing-the-agent-skills }

```bash
.dbFlow/setup.sh --agents                # asks for which agent
.dbFlow/setup.sh --agents claude,codex   # for both, without asking
```

This installs three skills:

| Skill | For | Scripts |
|---|---|---|
| `dbflow-exec-sql` | run SQL or PL/SQL, compile a unit, query the database | `exec-sql.sh` |
| `dbflow-build` | list the files of a patch, build an artifact, make a release | `build.sh`, `release.sh` |
| `dbflow-apply` | deploy an artifact to the development database | `apply.sh` |

| Target | Skills go to | Instructions go to |
|---|---|---|
| `claude` (Claude Code) | `.claude/skills/` | `CLAUDE.md` |
| `codex` (Codex and others that read `AGENTS.md`) | `.agents/skills/` | `AGENTS.md` |

**What the skills allow**

- `dbflow-apply` deploys only to the development database in the `apply.env` of the project. It asks you before it uses another instance, and before an init with `CLEAR_SCHEMA_ON_INIT=YES`.
- `dbflow-build` runs `release.sh` only after you agreed to that run with its source, target and version. It never chooses the version itself.

These are instructions to the agent, not a technical barrier. What an agent can really do is decided by the database user in `apply.env`.

**What happens to CLAUDE.md and AGENTS.md:** dbFlow adds a short block that tells the agent which skill to use, the **routing block**. It stands between `<!-- dbFlow:BEGIN skills -->` and `<!-- dbFlow:END skills -->`. The rest of the file stays as it is. If the file does not exist, it is created. If one file is a link to the other, the block is written once.

**After an update of dbFlow**, run `setup.sh --agents` again. `build.sh` and `exec-sql.sh` warn you while the skills are from another version. In CI mode, `--agents` without a value installs both.

### Removing the agent skills { #removing-the-agent-skills }

There is no uninstall command. To remove the skills by hand, in the project root:

1. Delete the skill folders: `.claude/skills/dbflow-exec-sql`, `.claude/skills/dbflow-build`, `.claude/skills/dbflow-apply`, and the same three below `.agents/skills/`. Delete `.claude/skills/` or `.agents/skills/` only if nothing else is left in them.
2. In `CLAUDE.md` and `AGENTS.md`, delete the lines from `<!-- dbFlow:BEGIN skills -->` to `<!-- dbFlow:END skills -->`, both included. Delete the file if nothing else is left in it.

`build.sh` and `exec-sql.sh` warn only about installed skills, so nothing complains once they are gone.
