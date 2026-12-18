# Env files hold only assignments and comments

dbFlow loads `build.env` and `apply.env` by sourcing them, so until now any shell code in them ran. When `setup.sh --apply` regenerates `apply.env` (#110, #112), lines are taken out of their context: an assignment inside an `if`/`case` block or a heredoc, or a line inside a multi-line quoted value, became an unconditional top-level assignment in the new file (`if [[ $STAGE == prod ]]; then MY_HOOK_VAR=prod; fi` turned into `MY_HOOK_VAR=prod` for every stage). dbFlux reads both files with `dotenv` as plain `KEY=value`, so logic in them was invisible to it, and the two tools could read the same file differently.

An env file (`build.env`, `apply.env`) now only assigns values to variables. Allowed lines:

- blank lines and comments, also indented
- `[export ]NAME=value`, also indented, with an optional trailing ` # comment`
- `[export ]NAME=( word word "quoted word" )`: a bash array on one line

A value or array element is, on one line, unquoted without spaces, `'single quoted'`, or `"double quoted"`, quoted as a whole (`A="${PROJECT}"_app`, `A="a"'b'` and `A=$'…'` are rejected). Values may refer to variables (`$NAME`, `${NAME}`), so older `build.env` files with `APP_SCHEMA=${PROJECT}_app` or `SCHEMAS=( $DATA_SCHEMA $LOGIC_SCHEMA $APP_SCHEMA )` keep working. Command substitution (`$(…)`, backticks), the old arithmetic `$[…]` (`B=$[Y]`, `B="$[Y]"`, `B=$[1+2]`, also in array elements and defaults: bash evaluates it as arithmetic, which expands the value of `Y` again and runs a `$(…)` hidden in a single-quoted value), parameter transformations (`${NAME@P}` runs the command substitutions in the value of `NAME`), references whose array index, substring offset or substring length is not a plain number (`${X[Y]}`, `${X[$Y]}`, `${X[i+1]}`, `${X:Y}`, `${X:0:Y}`: bash evaluates these as arithmetic, and arithmetic expands the value of `Y` again, running a `$(…)` hidden in a single-quoted value), indirect references (`${!Y}`, `"${!Y}"`, `${!Y:-x}`: bash expands the reference held in the value of `Y`, such as `X[$(…)]`, which runs the `$(…)`; the keys of an array, `${!X[@]}` and `${!X[*]}`, stay allowed), array elements whose explicit index is not a plain number (`A=( [Y]=v )`, `A=( [$Y]=v )`, `A=( [i+1]=v )`, `A=( ["k"]=v )`, `A=( []=v )`, `A=( [-1]=v )`: bash evaluates the index of an element as arithmetic too; the index has to be a plain number of digits, without a sign, followed by `=` or `+=`), `;`, `&&`, `||`, `|`, redirects, `if`/`case`/function blocks and values spanning several lines are rejected. A `#` inside quotes is part of the value.

`source_build_env` and `source_apply_env` check each file before sourcing it, so every script that loads one is checked, also `apply.sh` for the `build.env` of the artifact. Any other line stops every dbFlow script with an error naming the file, the line number and the line. The files are still sourced afterwards: the check only decides whether a file may be sourced, it is no parser of its own, so a value means exactly what bash makes of it.

## Considered Options

- **Keep sourcing anything, make `setup.sh --apply` smarter** (track blocks, heredocs and quotes while copying lines): rejected. It needs a shell parser in `setup.sh`, and dbFlux would still not see the logic.
- **Read the files with a parser of our own instead of sourcing them**: rejected. Values that refer to variables and the arrays in `build.env` would need their own expansion rules, and any difference from bash breaks existing projects quietly.
- **Only warn on other lines**: rejected. A warning that scrolls past in CI does not stop a stage-dependent value from going to the wrong stage.

## Consequences

- A project with logic in an env file stops with an error after upgrading and has to rewrite the line, e.g. write the full path instead of `$(pwd)/…`, or set the value per instance in that instance's `apply.env` instead of an `if` on `STAGE`.
- An array index, substring offset or substring length has to be a plain number (`${X[0]}`, `${X:1}`, `${X:0:3}`), or `@`/`*` as index (`${X[@]}`, `${#X[@]}`). A negative offset has to be written in double quotes (`"${X: -1}"`, `"${X:(-1)}"`): a space or parentheses are not allowed in an unquoted value. A `${X[Y]}` or `${X:Y}` has to be rewritten with the number itself.
- An array element with an explicit index that is not a plain number of digits (`A=( [Y]=v )`, `A=( []=v )`, `A=( [-1]=v )`) has to be rewritten with the number itself (`A=( [0]=v )`, `A=( [0]+=v )`) or without the index. An index before a quoted value is now allowed too (`A=( [12]="x" )`). A word is an index assignment only when the `]` that closes its leading `[` (bash pairs nested brackets, as in `[a[Y]]=v`) is directly followed by `=` or `+=`; other words with brackets stay literal and allowed (`"[A-Z]"`, `'[x]=y'`, `x[1]=y`, `[1]]=v`, `[1][Y]=v`). `A[Y]=v` and `A[0]=v` are no `NAME=value` lines and stay rejected.
- The old arithmetic `$[…]` is rejected whatever it holds, also `$[1+2]`: write the value itself (`B=3`), or escape or single-quote it when the text `$[…]` is meant (`\$[Y]`, `"\$[Y]"`, `'$[Y]'`). `$$[Y]` is the process id `$$` followed by literal text and stays allowed; `$$$[Y]` holds a `$[Y]` and is rejected.
- An indirect reference (`${!Y}`) has to be rewritten with the name it refers to. Only the keys of an array, `${!X[@]}` and `${!X[*]}`, stay allowed. Single-quoted text stays literal and is not checked (`'${X[Y]}'`).
- An `apply.env` holding a password that an older version wrote with GNU base64, wrapped after 76 characters, stops too: its lines have to be joined by hand, since `setup.sh --apply` loads the file first.
- `kept_apply_lines` keeps every own assignment of the previous `apply.env` as it is, without a `bash -n` check: a valid file can no longer hold blocks or multi-line values. Stored passwords are still written with the value that sourcing the file gives (#112).
- dbFlow and dbFlux read the same lines.
- A failing command in `build.env` can no longer happen. Unquoted globs still pass (`SCHEMAS=( db/* )`), so `source_build_env` still switches nullglob off while sourcing it.
