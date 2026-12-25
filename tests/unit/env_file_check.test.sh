#!/usr/bin/env bash
# Unit tests for env files (issue #114, docs/adr/0008-env-files-hold-only-assignments.md):
# build.env and apply.env only assign values to variables. source_build_env
# and source_apply_env check each file before sourcing it and stop on any other
# line, naming the file, the line number and the line. For apply.env, which
# holds passwords, the error names the variable instead of the line (#163).
# No database needed.
#
#   bash tests/unit/env_file_check.test.sh

DBFLOW_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT

failures=0
passes=0

pass() { passes=$((passes + 1)); echo "ok   - $1"; }
fail() { failures=$((failures + 1)); echo "FAIL - $1"; if [[ -n "${2:-}" ]]; then echo "       $2"; fi; }

assert_eq() {
  local name=$1 expected=$2 actual=$3
  if [[ "${expected}" == "${actual}" ]]; then pass "${name}"; else fail "${name}" "expected '${expected}', got '${actual}'"; fi
}

assert_contains() {
  local name=$1 needle=$2 haystack=$3
  if [[ "${haystack}" == *"${needle}"* ]]; then pass "${name}"; else fail "${name}" "expected to find '${needle}' in: ${haystack}"; fi
}

assert_not_contains() {
  local name=$1 needle=$2 haystack=$3
  if [[ "${haystack}" != *"${needle}"* ]]; then pass "${name}"; else fail "${name}" "did not expect '${needle}' in: ${haystack}"; fi
}

# new_dir : an empty project dir, prints its path
new_dir() {
  mktemp -d "${WORK}/project.XXXXXX"
}

# load <dir> <snippet> : sources lib.sh in a fresh bash in <dir>, runs
# load_project_env and then the snippet. Sets $out and $rc.
load() {
  out="$(cd "$1" && env -i PATH="${PATH}" HOME="${HOME}" bash -c \
    "source '${DBFLOW_DIR}/lib.sh'; load_project_env; $2" 2>&1 </dev/null)"
  rc=$?
}

#########################################
# allowed lines
#########################################

for env_name in build.env apply.env; do
  dir="$(new_dir)"
  cat > "${dir}/${env_name}" <<'EOF'
# a comment

   # an indented comment

PROJECT=foo
  INDENTED=yes
export EXPORTED=1
EMPTY=
EMPTY_WITH_COMMENT= # nothing here
PLAIN=a/b:c@d,e%f+g=h-i.j~k[0]{x}
WITH_HASH=a#b
SINGLE='a b; $(no) `no` | && > "x"'
DOUBLE="a b # not a comment"
DOUBLE_ESCAPED="say \"hi\" \\ \$HOME"
DOUBLE_DOLLAR_AT_END="cost: 5$"
STORED_PWD="!c2VjcmV0Cg=="
TICKET_MATCH="[A-Z]\+-[0-9]\+"
APP_SCHEMA=${PROJECT}_app
REF=$PROJECT
REF_IN_DOUBLE="${PROJECT}/x"
AT_IN_VALUE=me@example.com
AT_IN_DOUBLE="${PROJECT}@example.com"
AT_IN_DEFAULT=${MAIL:-me@example.com}
TRANSFORM_SINGLE='${PROJECT@P}'
TRAILING=value # a comment
TRAILING_QUOTED="value" # a comment
INTENT_PREFIXES=( Feat Fix )
INTENT_NAMES=(Features Fixes)
EMPTY_ARRAY=()
MY_SCHEMAS=( $PROJECT ${APP_SCHEMA} "quoted word" 'single word' )
ALL_SCHEMAS=( "${SCHEMAS[@]}" ${INTENT_PREFIXES[@]} )
ARRAY_WITH_COMMENT=( a b ) # a comment
export EXPORTED_ARRAY=( a )
INDEX_NUMBER=${INTENT_PREFIXES[0]}
INDEX_AT=${INTENT_PREFIXES[@]}
INDEX_STAR=${INTENT_PREFIXES[*]}
INDEX_COUNT=${#INTENT_PREFIXES[@]}
INDEX_AT_QUOTED="${INTENT_PREFIXES[@]}"
INDEX_SINGLE='${X[Y]}'
SUBSTR_OFFSET=${PROJECT:1}
SUBSTR_LENGTH=${PROJECT:0:2}
SUBSTR_NEGATIVE="${PROJECT: -1}"
SUBSTR_PARENS="${PROJECT:(-2)}"
SUBSTR_ARRAY=( "${INTENT_PREFIXES[@]:1:1}" )
DEFAULT_ASSIGN=${UNSET_A:=v}
DEFAULT_ALT=${PROJECT:+alt}
DEFAULT_ERROR=${PROJECT:?msg}
DEFAULT_PLAIN=${UNSET_B:-default}
KEYS_AT=${!INTENT_PREFIXES[@]}
KEYS_STAR="${!INTENT_PREFIXES[*]}"
ELEMENT_INDEX=( [0]=a [12]="x" [13]='y z' )
ELEMENT_INDEX_NO_SPACE=([0]=a b)
ELEMENT_INDEX_MIXED=( a [5]=b c )
ELEMENT_INDEX_APPEND=( [12]+=x [14]+="y" )
ELEMENT_BRACKETS=( "[A-Z]" '[x]=y' x[1]=y [Y] [Y]x=v )
ELEMENT_NOT_AN_INDEX=( [1]]=v [1][Y]=v [a]b]=v [[]=v )
OLD_ARITHMETIC_SINGLE='$[Y]'
OLD_ARITHMETIC_ESCAPED=\$[Y]
OLD_ARITHMETIC_ESCAPED_DOUBLE="\$[Y]"
OLD_ARITHMETIC_ARRAY=( '$[Y]' "\$[Y]" )
# $$ is the process id, followed by literal text: allowed
PID_BRACKETS=$$[Y]
PID_BRACKETS_DOUBLE="$$[Y]"
PID_BRACES=$${X[Y]}
PID_INDIRECT=$${!Y}
PID_SUBSTRING=$${X:Y}
EOF
  load "${dir}" 'echo "loaded: [${PROJECT}] [${APP_SCHEMA}] [${MY_SCHEMAS[2]}] [${DOUBLE}] [${INTENT_NAMES[1]}] [${INDEX_NUMBER}] [${INDEX_COUNT}] [${INDEX_SINGLE}] [${SUBSTR_OFFSET}] [${SUBSTR_LENGTH}] [${SUBSTR_NEGATIVE}] [${SUBSTR_PARENS}] [${SUBSTR_ARRAY[0]}] [${DEFAULT_ASSIGN}] [${DEFAULT_ALT}] [${DEFAULT_PLAIN}] [${KEYS_AT}] [${KEYS_STAR}] [${ELEMENT_INDEX[12]}] [${ELEMENT_INDEX[13]}] [${ELEMENT_INDEX_NO_SPACE[1]}] [${ELEMENT_INDEX_MIXED[6]}] [${ELEMENT_BRACKETS[0]}] [${ELEMENT_BRACKETS[1]}] [${ELEMENT_INDEX_APPEND[12]}] [${ELEMENT_INDEX_APPEND[14]}] [${ELEMENT_NOT_AN_INDEX[*]}] [${OLD_ARITHMETIC_SINGLE}] [${OLD_ARITHMETIC_ESCAPED}] [${OLD_ARITHMETIC_ESCAPED_DOUBLE}] [${OLD_ARITHMETIC_ARRAY[*]}] [${PID_BRACKETS#$$}] [${PID_BRACKETS_DOUBLE#$$}] [${PID_BRACES#$$}] [${PID_INDIRECT#$$}] [${PID_SUBSTRING#$$}]"'
  assert_eq "${env_name}: every allowed line form passes" "0" "${rc}"
  assert_contains "${env_name}: the file is sourced after the check" \
    "loaded: [foo] [foo_app] [quoted word] [a b # not a comment] [Fixes] [Feat] [2] [\${X[Y]}] [oo] [fo] [o] [oo] [Fix] [v] [alt] [default] [0 1] [0 1] [x] [y z] [b] [c] [[A-Z]] [[x]=y] [x] [y] [[1]]=v [1][Y]=v [a]b]=v [[]=v] [\$[Y]] [\$[Y]] [\$[Y]] [\$[Y] \$[Y]] [[Y]] [[Y]] [{X[Y]}] [{!Y}] [{X:Y}]" "${out}"
done

dir="$(new_dir)"
printf 'PROJECT=foo\r\nSTAGE=develop\r\n' > "${dir}/apply.env"
load "${dir}" 'echo loaded'
assert_eq "a file with CRLF line ends passes" "0" "${rc}"

dir="$(new_dir)"
printf 'PROJECT=foo\nSTAGE=develop' > "${dir}/apply.env"
load "${dir}" 'echo "loaded: [${STAGE}]"'
assert_contains "a last line without a line break passes and is sourced" "loaded: [develop]" "${out}"

#########################################
# rejected lines
#########################################

# rejected <description> <line>
# build.env: the error shows the line. apply.env: only its number, and the
# variable when there is one (#163).
rejected() {
  local description=$1 line=$2 env_name dir shown
  for env_name in build.env apply.env; do
    dir="$(new_dir)"
    printf '# first\nPROJECT=foo\n%s\nAFTER=1\n' "${line}" > "${dir}/${env_name}"
    load "${dir}" 'echo "went on"'
    assert_eq "${env_name}: ${description} stops the script" "1" "${rc}"
    shown=${line}
    [[ ${env_name} == build.env ]] || shown=""
    assert_contains "${env_name}: ${description}: the error names file and line number" \
      "./${env_name}:3: ${shown}" "${out}"
    if [[ ${env_name} == apply.env ]]; then
      assert_not_contains "apply.env: ${description}: the error does not show the line" "./apply.env:3: ${line}" "${out}"
    fi
    assert_not_contains "${env_name}: ${description}: nothing runs after the error" "went on" "${out}"
  done
}

rejected "command substitution" 'NOW=$(date)'
rejected "command substitution in double quotes" 'NOW="today $(date)"'
rejected "command substitution in a default" 'X=${Y:-$(date)}'
rejected "backticks" 'NOW=`date`'
rejected "backticks in double quotes" 'NOW="`date`"'
rejected "a semicolon" 'A=1; B=2'
rejected "&&" 'A=1 && B=2'
rejected "||" 'A=1 || B=2'
rejected "a pipe" 'A=1 | cat'
rejected "a redirect" 'A=1 > out.txt'
rejected "an input redirect" 'A=1 < in.txt'
rejected "an if line" 'if [[ ${STAGE} == prod ]]; then'
rejected "a fi line" 'fi'
rejected "a one-line if" 'if [[ $STAGE == prod ]]; then MY_HOOK_VAR=prod; fi'
rejected "a case line" 'case ${STAGE} in'
rejected "a function" 'f() { echo x; }'
rejected "a function keyword" 'function f {'
rejected "a command" 'echo hello'
rejected "a command with a variable in front" 'A=1 echo hello'
rejected "an unterminated double quoted value" 'MULTI="first'
rejected "an unterminated single quoted value" "MULTI='first"
rejected "a trailing backslash" 'A=first\'
rejected "a value with spaces, unquoted" 'A=a b'
rejected "an array spanning several lines" 'A=( a'
rejected "an array with a comment inside" 'A=( a #b )'
rejected "export without a value" 'export A'
rejected "an append" 'A+=x'
rejected "a heredoc" 'cat <<EOF'
rejected "a value mixing double quotes and unquoted text" 'A="${PROJECT}"_app'
rejected "a value mixing double and single quotes" "A=\"a\"'b'"
rejected "an ANSI-C quoted value" "A=\$'ab'"
rejected "a parameter transformation" 'A=${X@P}'
rejected "a parameter transformation in double quotes" 'A="x ${X@P} y"'
rejected "a parameter transformation after a single quote in double quotes" 'A="it'"'"'s ${X@P}"'
rejected "a parameter transformation of an array" 'A=( "${X[@]@Q}" )'
rejected "a parameter transformation in a default" 'A=${Y:-${X@E}}'
rejected "an indirect parameter transformation" 'A=${!X@P}'
rejected "an array index that is not a number" 'A=${X[Y]}'
rejected "an array index that is a variable" 'A=${X[$Y]}'
rejected "an array index that is an expression" 'A=${X[i+1]}'
rejected "an array index that is not a number, in double quotes" 'A="x ${X[Y]} y"'
rejected "an array index that is not a number, in an array element" 'A=( a "${X[Y]}" )'
rejected "an array index that is not a number, in a default" 'A=${B:-${X[Y]}}'
rejected "the length of an array element whose index is not a number" 'A=${#X[Y]}'
rejected "a substring offset that is not a number" 'A=${X:Y}'
rejected "a substring length that is not a number" 'A=${X:0:Y}'
rejected "a substring offset that is not a number, in double quotes" 'A="x ${X:Y} y"'
rejected "a substring length that is not a number, in an array element" 'A=( a "${X:0:Y}" )'
rejected "a substring offset that is not a number, in a default" 'A=${B:-${X:Y}}'
rejected "a substring offset of an array that is not a number" 'A=( "${X[@]:Y}" )'
rejected "an indirect reference" 'A=${!Y}'
rejected "an indirect reference in double quotes" 'A="${!Y}"'
rejected "an indirect reference with a default" 'A=${!Y:-x}'
rejected "an indirect reference in an array element" 'A=( a "${!Y}" )'
rejected "an indirect reference in a default" 'A=${B:-${!Y}}'
rejected "an indirect reference to an array element" 'A=${!Y[0]}'
rejected "an array element index that is not a number" 'A=( [Y]=v )'
rejected "an array element index that is a variable" 'A=( [$Y]=v )'
rejected "an array element index that is a braced variable" 'A=( [${Y}]=v )'
rejected "an array element index that is an expression" 'A=( [i+1]=v )'
rejected "an array element index in double quotes" 'A=( ["$Y"]=v )'
rejected "an array element index that is a quoted string" 'A=( ["k"]=v )'
rejected "an array element index that is not a number, before a quoted value" 'A=( [Y]="v" )'
rejected "a negative array element index" 'A=( [-1]=x )'
rejected "a negative array element index, before a quoted value" 'A=( [-1]="x" )'
rejected "a negative array element index, appended" 'A=( [-1]+=x )'
rejected "an array element index in parentheses" 'A=( [(1)]=x )'
rejected "an empty array element index" 'A=( []=v )'
rejected "an array element index that is not a number, appended" 'A=( [Y]+=v )'
rejected "an array element index with brackets inside" 'A=( [a[1]]=v )'
rejected "an array element index with a variable in brackets inside" 'A=( [a[Y]]=v )'
rejected "an array element index ending in a backslash" 'A=( [Y\]=v )'
rejected "an array element index that is not a number, without spaces" 'A=([Y]=v)'
rejected "an array element index that is not a number, after valid elements" 'A=( a [0]=b "c" [Y]=v )'
rejected "an array element index that is not a number, in an exported array" 'export A=( [Y]=v )'
rejected "an array element assignment outside an array" 'A[Y]=v'
rejected "old arithmetic" 'B=$[Y]'
rejected "old arithmetic in double quotes" 'B="$[Y]"'
rejected "old arithmetic with plain numbers" 'B=$[1+2]'
rejected "old arithmetic in an array element" 'A=( $[Y] )'
rejected "old arithmetic in a double quoted array element" 'A=( "$[Y]" )'
rejected "old arithmetic in a default" 'B=${A:-$[Y]}'
rejected "old arithmetic after the process id" 'B=$$$[Y]'
rejected "an array index that is not a number after the process id" 'B=$$${X[Y]}'
rejected "an indirect reference after the process id" 'B=$$${!Y}'

dir="$(new_dir)"
printf 'A=1\nMULTI="first\nsecond"\nB=2\n' > "${dir}/apply.env"
load "${dir}" 'echo "went on"'
assert_eq "a value spanning several lines stops the script" "1" "${rc}"
assert_contains "a value spanning several lines: the error names its first line" './apply.env:2: MULTI' "${out}"
assert_not_contains "a value spanning several lines: the error does not show the value" 'first' "${out}"

dir="$(new_dir)"
printf 'A=$(date)\nB=1\nC=`date`\n' > "${dir}/apply.env"
load "${dir}" 'echo "went on"'
assert_contains "every invalid line is named: the first" './apply.env:1: A' "${out}"
assert_contains "every invalid line is named: the second" './apply.env:3: C' "${out}"
assert_not_contains "apply.env: no value of an invalid line is shown" 'date' "${out}"
assert_contains "the error lists the allowed lines, export included" \
  'Allowed: blank lines, comments, NAME=value, export NAME=value and NAME=( ... ) on one line.' "${out}"

# the lines of apply.env can hold secrets, in every form a line can be wrong (#163)
dir="$(new_dir)"
printf 'DB_APP_PWD=my s3cret\nexport TOKEN=s3cret two\nDB_ADMIN_PWD: s3cret\nlowers3cret=a b\ns3cret"\n' > "${dir}/apply.env"
load "${dir}" 'true'
assert_eq "apply.env with a secret on an invalid line stops the script" "1" "${rc}"
assert_not_contains "apply.env: a secret on an invalid line is not shown" 's3cret' "${out}"
assert_contains "apply.env: the variable of an invalid line is named" './apply.env:1: DB_APP_PWD' "${out}"
assert_contains "apply.env: an exported variable is named" './apply.env:2: TOKEN' "${out}"
assert_contains "apply.env: a line without a variable is given by its number" './apply.env:3: ' "${out}"

dir="$(new_dir)"
printf 'A=$(date)\n' > "${dir}/build.env"
load "${dir}" 'true'
assert_contains "build.env: the invalid line is shown" './build.env:1: A=$(date)' "${out}"

dir="$(new_dir)"
printf 'A=$(touch sourced)\n' > "${dir}/build.env"
load "${dir}" 'true'
assert_eq "an invalid build.env is not sourced" "no" "$([[ -e ${dir}/sourced ]] && echo yes || echo no)"

dir="$(new_dir)"
printf 'A=$(touch sourced)\n' > "${dir}/apply.env"
load "${dir}" 'true'
assert_eq "an invalid apply.env is not sourced" "no" "$([[ -e ${dir}/sourced ]] && echo yes || echo no)"

# bash evaluates an array index (also an element index [Y]=v in an array
# assignment) or substring offset as arithmetic, and an indirect reference
# ${!Y} expands the reference held in Y: both run a $(...) hidden in the value
# of a variable, and so does the old arithmetic $[Y]
for ref in '${X[Y]}' '${X[$Y]}' '${X:Y}' '${X:0:Y}' '${!Y}' '"${!Y}"' '${!Y:-x}' '( [Y]=v )' \
           '( [a[Y]]=v )' '( [Y\]=v )' '$[Y]' '"$[Y]"' '( $[Y] )' '( "$[Y]" )' '${B:-$[Y]}'; do
  dir="$(new_dir)"
  printf "X=( a b )\nY='a[\$(touch sourced)]'\nA=%s\n" "${ref}" > "${dir}/apply.env"
  load "${dir}" 'true'
  assert_contains "A=${ref} with a command hidden in Y stops the script" "./apply.env:3: A" "${out}"
  assert_eq "A=${ref} with a command hidden in Y is not sourced" "no" "$([[ -e ${dir}/sourced ]] && echo yes || echo no)"
done

#########################################
# the files setup.sh generates pass
#########################################

COMMON=( wiz_build_branch=develop wiz_create_changelogs=Y wiz_chl_schema=foo_app wiz_depot_path=_depot
         wiz_stage=develop wiz_sqlcli=sqlplus wiz_logpath=_log wiz_clear_schema_on_init=NO
         wiz_app_id_map=100:200 TEAMS_WEBHOOK_URL='https://hook.example.com/x?a=1&b=c d'
         VAR_LIST=LOG_PATH:STAGE )
SQLNET=( wiz_conn_mode=SQLNET wiz_db_tns=localhost:1521/freepdb1 wiz_db_admin_user=sys wiz_db_app_user=foo
         wiz_db_app_pwd='p@ss "word" $x' wiz_db_admin_pwd=admin_secret )
REST=( wiz_conn_mode=REST wiz_rest_sql_url=https://example.com/ords/ws/dbflow/deploy
       wiz_rest_app_schema=foo wiz_rest_workspace=ws wiz_rest_client_token='tok en$'
       wiz_rest_oauth_token_url=https://example.com/ords/oauth/token wiz_rest_oauth_basic_b64=abc )

# generate <mode> <conn vars...> : setup.sh -g foo -w in a new project. Sets $dir, $out, $rc.
generate() {
  local mode=$1
  shift
  dir="$(new_dir)"
  ln -s "${DBFLOW_DIR}" "${dir}/.dbFlow"
  out="$(cd "${dir}" && env -i PATH="${PATH}" HOME="${HOME}" TERM=dumb wiz_project_mode="${mode}" \
           "${COMMON[@]}" "$@" bash .dbFlow/setup.sh -g foo -w 2>&1 </dev/null)"
  rc=$?
}

for mode in S M F; do
  generate "${mode}" "${SQLNET[@]}"
  assert_eq "generated ${mode} x SQLNET: setup.sh exits 0" "0" "${rc}"
  load "${dir}" 'echo "loaded: [${INTENT_PREFIXES[1]}] [${TICKET_MATCH}]"'
  assert_eq "generated ${mode} x SQLNET: build.env and apply.env pass" "0" "${rc}"
  assert_contains "generated ${mode} x SQLNET: the arrays and TICKET_MATCH are loaded" 'loaded: [Fix] [[A-Z]\+-[0-9]\+]' "${out}"
done

generate S "${SQLNET[@]}"
assert_contains "generated apply.env holds a stored password" 'DB_APP_PWD="!' "$(cat "${dir}/apply.env")"
out="$(cd "${dir}" && env -i PATH="${PATH}" HOME="${HOME}" TERM=dumb "${COMMON[@]}" "${SQLNET[@]}" \
         wiz_db_app_pwd= wiz_db_admin_pwd= bash .dbFlow/setup.sh -a -w 2>&1 </dev/null)"
rc=$?
assert_eq "regenerated apply.env with the stored passwords kept: setup.sh exits 0" "0" "${rc}"
load "${dir}" 'echo loaded'
assert_eq "regenerated apply.env with the stored passwords kept passes" "0" "${rc}"

generate S "${REST[@]}"
assert_eq "generated S x REST: setup.sh exits 0" "0" "${rc}"
load "${dir}" 'echo "loaded: [${REST_CLIENT_TOKEN}]"'
assert_contains "generated S x REST: build.env and apply.env pass" 'loaded: [tok en$]' "${out}"

#########################################
# every dbFlow script stops the same way
#########################################

# exec-sql.sh prints its usage before loading the env files: give it arguments
for script in apply.sh build.sh setup.sh exec-sql.sh; do
  args=( --help )
  [[ ${script} == exec-sql.sh ]] && args=( foo "select 1 from dual;" )
  for env_name in build.env apply.env; do
    dir="$(new_dir)"
    ln -s "${DBFLOW_DIR}" "${dir}/.dbFlow"
    printf 'PROJECT=foo\nPROJECT_MODE=SINGLE\n' > "${dir}/build.env"
    printf 'DB_TNS=localhost:1521/freepdb1\nDB_APP_USER=foo\nDB_APP_PWD=secret\n' > "${dir}/apply.env"
    printf 'if [[ $STAGE == prod ]]; then MY_HOOK_VAR=prod; fi\n' >> "${dir}/${env_name}"
    line_nr=$(wc -l < "${dir}/${env_name}" | tr -d ' ')
    out="$(cd "${dir}" && env -i PATH="${PATH}" HOME="${HOME}" bash ".dbFlow/${script}" "${args[@]}" 2>&1 </dev/null)"
    rc=$?
    assert_eq "${script}: an invalid ${env_name} stops the script" "1" "${rc}"
    shown='if [[ $STAGE == prod ]]; then MY_HOOK_VAR=prod; fi'
    [[ ${env_name} == build.env ]] || shown="(line not shown"
    assert_contains "${script}: an invalid ${env_name}: the error names file and line number" \
      "./${env_name}:${line_nr}: ${shown}" "${out}"
  done
done

# scripts that load only one of the files
for script_env in release.sh:build.env gentest.sh:build.env genchlog.sh:build.env test_webhook.sh:apply.env; do
  script=${script_env%%:*}
  env_name=${script_env#*:}
  dir="$(new_dir)"
  ln -s "${DBFLOW_DIR}" "${dir}/.dbFlow"
  printf 'PROJECT=foo\nA=$(touch sourced)\n' > "${dir}/${env_name}"
  out="$(cd "${dir}" && env -i PATH="${PATH}" HOME="${HOME}" bash ".dbFlow/${script}" --help 2>&1 </dev/null)"
  rc=$?
  assert_eq "${script}: an invalid ${env_name} stops the script" "1" "${rc}"
  shown='A=$(touch sourced)'
  [[ ${env_name} == build.env ]] || shown="A (value not shown"
  assert_contains "${script}: an invalid ${env_name}: the error names file and line number" \
    "./${env_name}:2: ${shown}" "${out}"
  assert_eq "${script}: an invalid ${env_name} is not sourced" "no" "$([[ -e ${dir}/sourced ]] && echo yes || echo no)"
done

# apply.sh sources the build.env from the artifact again after extracting it
dir="$(new_dir)"
ln -s "${DBFLOW_DIR}" "${dir}/.dbFlow"
mkdir -p "${dir}/_depot/develop" "${dir}/stage/db/app"
printf 'PROJECT=demo\nPROJECT_MODE=SINGLE\nAPP_SCHEMA=app\n' > "${dir}/build.env"
printf 'DB_APP_USER=APP_DEV\nDB_APP_PWD=secret\nDB_TNS=db:1521/pdb\nCONN_MODE=SQLNET\nDEPOT_PATH=_depot\nSTAGE=develop\nLOG_PATH=_logs\n' > "${dir}/apply.env"
printf 'PROJECT=demo\nPROJECT_MODE=SINGLE\nAPP_SCHEMA=app\nA=$(touch sourced)\n' > "${dir}/stage/build.env"
echo "prompt init" > "${dir}/stage/db/app/init_app_1.0.0.sql"
(cd "${dir}/stage" && tar -czf "${dir}/_depot/develop/init_1.0.0.tar.gz" .)
rm -rf "${dir}/stage"
# no database: a sqlplus, sql or curl that is reached fails
stub_bin="$(new_dir)"
for stub in sqlplus sql curl; do printf '#!/usr/bin/env bash\necho "stub %s reached"\nexit 1\n' "${stub}" > "${stub_bin}/${stub}"; chmod +x "${stub_bin}/${stub}"; done
out="$(cd "${dir}" && env -i PATH="${stub_bin}:${PATH}" HOME="${HOME}" DBFLOW_JENKINS=1 bash .dbFlow/apply.sh --init --version 1.0.0 2>&1 </dev/null)"
rc=$?
assert_eq "apply.sh: an invalid build.env in the artifact stops the script" "1" "${rc}"
assert_contains "apply.sh: an invalid build.env in the artifact: the error names file, line number and line" \
  './build.env:4: A=$(touch sourced)' "${out}"
assert_eq "apply.sh: an invalid build.env in the artifact is not sourced" "no" "$([[ -e ${dir}/sourced ]] && echo yes || echo no)"

#########################################
echo
echo "${passes} passed, ${failures} failed"
[[ ${failures} -eq 0 ]]
