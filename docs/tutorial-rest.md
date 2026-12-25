# 6. REST mode { #rest-mode }

**Goal:** you deploy the todo application over HTTPS into an APEX workspace that you cannot reach with SQL*Net.

**You need:**

- the result of [First project](tutorial-first-project.md)
- an APEX workspace with an empty schema, for example a free one on [oracleapex.com](https://oracleapex.com)
- `curl`, `jq` and `zip` on your machine

All `cd` commands on this page start in the folder `todos`. The examples use these names, replace them with yours:

| | Example |
|---|---|
| Workspace | `MYWORKSPACE` |
| Schema | `MYSCHEMA` |
| ORDS alias of the schema | `myalias` |

## 1. REST-enable the schema

Log in to the workspace and open **SQL Workshop > RESTful Services**. If APEX offers to register the schema with ORDS, do that. The page then shows the **schema alias**. You need it in step 3.

## 2. Create an instance directory

```bash
cd sources
.dbFlow/setup.sh --copyto "../instances/hosted"
cd ../instances/hosted
```

## 3. Switch it to REST

```bash
.dbFlow/setup.sh --apply
```

Answer these questions, and press Enter for all others:

| Question | Answer |
|---|---|
| Which connection mode should be used? | `REST` |
| Enter REST target workspace | `MYWORKSPACE` |
| Enter REST target app schema | `MYSCHEMA` |
| Enter ORDS base URL | `https://oracleapex.com/ords` |
| Enter ORDS alias | `myalias` |
| Enter app id mapping | `108:9108`, with a free application id as the second number |
| Enter path to depot | `../../_depot` |
| Enter stage of this configuration | `master` |

Application ids are unique on an APEX instance. That is why the application gets another id here.

## 4. Install rest_compile

This package receives the deployments. First get the script for your mode:

```bash
.dbFlow/setup.sh --refresh-rest-setup
```

Then open **SQL Workshop > SQL Scripts** in your workspace, upload `db/_setup/rest_compile/install.sql` and run it. At the end of the result, it prints the lines for `apply.env`. Copy the values of these two:

```bash title="apply.env"
REST_OAUTH_BASIC_B64=<value from the output>
REST_CLIENT_TOKEN=<value from the output>
```

`apply.env` already contains both names. Remove the `#` in front of `REST_CLIENT_TOKEN`.

!!! warning "The client token is shown only once"

    If you lose it, you can [create a new one](rest-mode.md#rotating-the-client-token).

## 5. Check the connection

```bash
.dbFlow/scripts/setup/rest_compile/test_endpoints.sh
```

This changes nothing on the target. The last line must say `0 failed`. Some tests are skipped, that is fine.

## 6. Deploy

The artifact is the one you built for production in the first tutorial. The command is the same, too:

```bash
.dbFlow/apply.sh --init --version 1.0.0
```

Answer `y`. The application is now in your workspace, with the id you chose.

## What happened

- An artifact does not know how it will be deployed. `CONN_MODE` in `apply.env` decides.
- dbFlow sent every file to rest_compile, which ran it in your schema. The table `rest_compile_logs` has a row for each request.
- Later patches work the same way: build once, and apply them in each instance directory, in the order you built them.

!!! warning "Before you use it for real"

    Whoever has these credentials can run any SQL in the schema. Read [Secure operation](rest-mode.md#secure-operation).

**More about this:** [REST mode](rest-mode.md) · [APEX import targets](deployment.md#apex-import-targets)
