# 7. CI pipeline with GitHub Actions { #ci-pipeline }

**Goal:** you push a version tag, and GitHub Actions builds the patch and deploys it to production.

**You need:**

- the result of [First project](tutorial-first-project.md)
- a repository on GitHub for it
- a [self-hosted runner](https://docs.github.com/en/actions/hosting-your-own-runners) on a Linux machine that can reach the production database, with Git and SQL*Plus installed

GitHub's own machines usually cannot reach a database in your network. A self-hosted runner can, because it runs there.

All `cd` commands on this page start in the folder `todos`.

## 1. Store the connection on GitHub

Open **Settings > Secrets and variables > Actions** in your repository, and create:

| Kind | Name | Value |
|---|---|---|
| Secret | `DB_APP_PWD` | the password of the user `todo` in production |
| Variable | `DB_TNS` | the connection, such as `dbserver:1521/freepdb2` |

## 2. Mark what is in production now

The pipeline compares the new tag with the previous one. So give the current state of `master` a tag, before anything new is merged:

```bash
cd sources
git checkout master
git tag before-pipeline
```

## 3. Add the workflow

```bash
git checkout develop
```

```yaml title=".github/workflows/deploy.yml"
name: Deploy to production

on:
  push:
    tags: ["[0-9]+.[0-9]+.[0-9]+"]

permissions:
  contents: read

concurrency: production

jobs:
  deploy:
    runs-on: self-hosted
    environment: production
    env:
      DBFLOW_JENKINS: "YES"     # CI mode: never ask
      CONN_MODE: SQLNET
      SQLCLI: sqlplus
      STAGE: master
      LOG_PATH: _logs
      VAR_LIST: STAGE
      DB_TNS: ${{ vars.DB_TNS }}
      DB_APP_USER: todo
      VERSION: ${{ github.ref_name }}

    steps:
      - uses: actions/checkout@v7
        with:
          fetch-depth: 0        # all commits and tags, to compare them
          submodules: true      # dbFlow itself

      - name: Build the patch
        env:
          DEPOT_PATH: _depot
        run: |
          git checkout -B master
          previous=$(git describe --tags --abbrev=0 "${VERSION}^")
          .dbFlow/build.sh --patch --version "${VERSION}" --start "${previous}" --end "${VERSION}" --transferall

      - name: Deploy it
        env:
          DEPOT_PATH: ../_depot
          DB_APP_PWD: ${{ secrets.DB_APP_PWD }}
        run: |
          mkdir _instance
          cp -R .dbFlow _instance/
          cd _instance
          .dbFlow/apply.sh --patch --version "${VERSION}"

      - name: Keep the artifact and the logs
        if: always()
        uses: actions/upload-artifact@v7
        with:
          name: deployment-${{ github.ref_name }}
          path: |
            _depot
            _instance/_logs
```

Four details matter:

- **`git checkout -B master`**: GitHub checks out the tag without a branch. dbFlow needs the name of the branch for the folder in the depot.
- **`--transferall`**: the folder `_instance` is empty at the start of each run. With this option the artifact contains all files, including `build.env`. In the database, still only the changed ones run. **Without it, nothing would be installed**, and the run would still be green.
- **The folder `_instance`**: on `master`, `apply.sh` commits and pushes the instance directory if it is a Git repository. In a folder of its own it does not touch your sources.
- **The password** is only in the step that needs it. There is no `apply.env`, because all its variables come from the environment.

## 4. Change something

```sql title="db/todo/views/done_tasks.sql"
create or replace view done_tasks as
select tsk_id,
       tsk_title,
       tsk_modified_at as tsk_done_at
  from tasks
 where tsk_done_yn = 'Y';
```

```bash
git add .
.dbFlow/build.sh --patch --version 1.5.0 --cached --apply
git commit -m "Feat: view with the finished tasks"
```

## 5. Connect the project to GitHub

Skip this if `origin` already points to your repository on GitHub:

```bash
git remote add origin https://github.com/<you>/<repository>.git
```

If `origin` is the local folder from the tutorial [Releasing through the stages](tutorial-release.md), use `git remote set-url origin` instead of `git remote add origin`.

## 6. Release

```bash
git checkout master
git merge develop
git tag 1.5.0
git push origin develop master before-pipeline 1.5.0
git checkout develop
```

Open the tab **Actions** in your repository. When the run is green, check that the view is there:

```bash
cd ../instances/prod
.dbFlow/exec-sql.sh todo "select count(*) from done_tasks;"
```

If a deployment fails, `apply.sh` ends with an error, and the run turns red. The logs are in the artifact of the run.

## Good to know

- **Approval:** in **Settings > Environments > production** you can name people who have to approve each deployment.
- **Production has two ways in now.** Deploy either from the pipeline or by hand, not both. The pipeline does not know what you deployed by hand.

## The same with GitLab or Jenkins

The two script steps stay the same. Only the frame around them is different:

| | GitHub Actions | GitLab CI | Jenkins (multibranch pipeline) |
|---|---|---|---|
| Run for a tag | `on: push: tags` | `rules: - if: $CI_COMMIT_TAG` | `when { buildingTag() }` |
| Name of the version | `github.ref_name` | `$CI_COMMIT_TAG` | `env.TAG_NAME` |
| All commits | `fetch-depth: 0` | `GIT_DEPTH: 0` | clone without "shallow clone" |
| The submodule | `submodules: true` | `GIT_SUBMODULE_STRATEGY: normal` | "Advanced sub-modules behaviours" |
| The password | a secret | a masked and protected CI/CD variable | `credentials('todo-db-pwd')` |
| Keep the logs | `upload-artifact` | `artifacts: paths:` | `archiveArtifacts` |

**More about this:** [Running in CI](deployment.md#running-in-ci) · [Passwords in a pipeline](deployment.md#passwords-in-a-pipeline)
