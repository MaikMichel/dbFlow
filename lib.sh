#!/usr/bin/env bash

# Enable xtrace if DEBUG is set (checked again after build.env, see source_build_env)
function enable_debug_xtrace() {
  if [[ ${DEBUG-} =~ ^1|yes|true$ ]]; then
    set -o xtrace       # Trace the execution of the script (debug)
  fi
}
enable_debug_xtrace

# A better class of script...
set -o errexit          # Exit on most errors (see the manual)
set -o errtrace         # Make sure any error trap is inherited
# set -o nounset          # Disallow expansion of unset variables
set -o pipefail         # Use last non-zero exit code in a pipeline

# null value in array
shopt -s nullglob

# Reset
NC="\033[0m"       # Text Reset

# Regular Colors
BLACK="\033[0;30m"        # Black
RED="\033[0;31m"          # Red
REDB="\033[1;41m"         # BoldRedBack
GREEN="\033[0;32m"        # Green
BGREEN="\033[1;32m"        # Green
YELLOW="\033[0;33m"       # Yellow
BLUE="\033[0;34m"         # Blue
PURPLE="\033[0;35m"       # Purple
CYAN="\033[0;36m"         # Cyan
BCYAN="\033[1;36m"         # Cyan
BWHITE="\033[1;97m"       # White
WHITE="\033[0;97m"        # White
LWHITE="\033[1;30m"       # White
BYELLOW="\033[30;48;5;82m"  # Yellow
BORANGE="\033[38;5;208m"    # Orange
BUNLINE="\033[1;4m"
BGRAY="\033[0;90m"
BLBACK="\033[30;48;5;81m"

# Central ANSI building blocks used by dbFlow scripts
# (kept code-identical to historical values from apply.sh)
ESC="\033"
BSE_RESET="[0m"
BSE_DGRAY="[90m"
BSE_LBLUE="[38;5;74m"
BSE_REDBGR="[41m"
BSE_LVIOLETE="[38;5;68m"
BSE_GREENBGR="[48;5;28m"
BSE_GREEN="[38;5;28m"
BSE_ORANGEBGR="[48;5;172m"
BSE_ORANGE="[38;5;172m"
BSE_RED="[31m"

LIBSOURCED="TRUE"

NUMBERPATTERN='^[0-9]+$'

THIS_OS=$(uname)


# Environment overrides (docs/adr/0002-environment-overrides-apply-env.md):
# every variable that exists in the environment when a script starts wins over
# the same variable in apply.env, even when it is empty.
#
# record_environment saves the names and values of all variables in the
# environment. lib.sh calls it when it is sourced, so scripts source lib.sh
# first and then call load_project_env: a value from build.env is not an
# environment value. The saved values stay in this shell; only the names and
# the owner (this process) are exported. A dbFlow script started by the owner
# (setup.sh runs the install_*.sh scripts) reuses the names, see
# reuse_environment, instead of taking the owner's exports for environment
# values. A recording that does not come from the parent is stale and ignored.
function record_environment() {
  local name names=" "
  unset DBFLOW_ENV_PRINTED_NAMES
  for name in $(compgen -e); do
    if [[ ${name} == DBFLOW_ENV_* ]]; then continue; fi
    names="${names}${name} "
    printf -v "DBFLOW_ENV_SAVED_${name}" '%s' "${!name}"
  done
  DBFLOW_ENV_NAMES=${names}
  hand_down_environment
}

# reuse_environment: in a script started by the owner of the recording, the
# environment values are the owner's names that are still in the environment,
# with the values the owner handed down. The owner puts back the environment
# value of every variable apply.env defines, so these match what the owner
# started with, unless the owner changed them on purpose afterwards.
function reuse_environment() {
  local name names=" " current
  current=" $(compgen -e | tr '\n' ' ') "
  for name in ${DBFLOW_ENV_NAMES}; do
    if [[ ${current} == *" ${name} "* ]]; then
      names="${names}${name} "
      printf -v "DBFLOW_ENV_SAVED_${name}" '%s' "${!name}"
    fi
  done
  DBFLOW_ENV_NAMES=${names}
  hand_down_environment
}

# hand_down_environment: exports the names and makes this process the owner.
# An interactive shell that sourced lib.sh hands nothing down: what is
# exported there later is an environment value for the next run.
function hand_down_environment() {
  DBFLOW_ENV_RECORDED_IN=$$
  if [[ $- == *i* ]]; then
    export -n DBFLOW_ENV_NAMES DBFLOW_ENV_PRINTED_NAMES 2>/dev/null
    unset DBFLOW_ENV_OWNER_PID
  else
    export DBFLOW_ENV_NAMES
    export DBFLOW_ENV_OWNER_PID=$$
  fi
}

# is_from_environment <name>: true when <name> was in the environment at start
function is_from_environment() {
  [[ ${DBFLOW_ENV_NAMES:-} == *" $1 "* ]]
}

# load_project_env [dir]
# Loads the project in <dir>, the project root (default .): build.env, then
# apply.env with the environment overrides. A missing file is skipped.
# source_build_env and source_apply_env check each file first: an env file that
# holds anything but assignments and comments stops the script. Then the
# schemas and their folders below <dir>/db are determined: they depend on
# PROJECT_MODE and the *_SCHEMA settings from build.env.
function load_project_env() {
  local dir=${1:-.}

  if [[ -e ${dir}/build.env ]]; then
    source_build_env "${dir}/build.env"
  fi

  if [[ -e ${dir}/apply.env ]]; then
    source_apply_env "${dir}/apply.env"
  fi

  define_folders_and_schemas "${dir}"
}

# Env files (docs/adr/0008-env-files-hold-only-assignments.md): build.env and
# apply.env only assign values to variables. Allowed lines, each on its own:
#   - blank lines and comments, also indented
#   - [export ]NAME=value, also indented, with an optional trailing " # comment"
#   - [export ]NAME=( word word ... ): a bash array on one line
# A value or array element is unquoted without spaces, 'single quoted' or
# "double quoted". Values may refer to variables ($NAME, ${NAME}), but command
# substitution, the old arithmetic $[...], parameter transformations, indirect
# references (${!NAME}), array indexes and substring offsets or lengths that
# are not a plain number, array elements whose index is not a plain number
# (A=( [Y]=v )), ;, &&, ||, |, redirects, blocks and values spanning several
# lines are rejected. The files are still sourced, this is no parser of its
# own.
ENV_FILE_NAME='[A-Za-z_][A-Za-z0-9_]*'
ENV_FILE_SINGLE_QUOTED="'[^']*'"
# a $ must not start a command substitution: it is followed by anything but (
ENV_FILE_DOUBLE_QUOTED='"([^"\\`$]|\\.|\$+([^"\\`$(]|\\.))*\$*"'
ENV_FILE_UNQUOTED_CHAR='[^[:space:]'"'"'"\\`;&|<>()]|\\[^[:space:]]'
ENV_FILE_UNQUOTED_FIRST_CHAR='[^[:space:]#'"'"'"\\`;&|<>()]|\\[^[:space:]]'
ENV_FILE_VALUE="(${ENV_FILE_SINGLE_QUOTED}|${ENV_FILE_DOUBLE_QUOTED}|(${ENV_FILE_UNQUOTED_CHAR})+)"
# the explicit index of an array element, [N]= or [N]+=, where N is a plain
# number of digits (bash rejects a negative one, [-1]=x, as a bad subscript)
ENV_FILE_ELEMENT_INDEX='\[[0-9]+\]\+?='
# in an array, a word starting with # is a comment; a quoted element may have
# an index, [0]="x" (an unquoted one, [0]=x, is checked by
# is_env_file_unsafe_element_index)
ENV_FILE_ELEMENT="((${ENV_FILE_ELEMENT_INDEX})?(${ENV_FILE_SINGLE_QUOTED}|${ENV_FILE_DOUBLE_QUOTED})|(${ENV_FILE_UNQUOTED_FIRST_CHAR})(${ENV_FILE_UNQUOTED_CHAR})*)"
ENV_FILE_END='([[:space:]]+#.*)?[[:space:]]*$'
# the start of an assignment; BASH_REMATCH[2] is the name of the variable
ENV_FILE_ASSIGN="^[[:space:]]*(export[[:space:]]+)?(${ENV_FILE_NAME})="
ENV_FILE_LINE_RE="${ENV_FILE_ASSIGN}${ENV_FILE_VALUE}?${ENV_FILE_END}"
ENV_FILE_ARRAY_RE="${ENV_FILE_ASSIGN}\\([[:space:]]*(${ENV_FILE_ELEMENT}[[:space:]]+)*(${ENV_FILE_ELEMENT})?[[:space:]]*\\)${ENV_FILE_END}"

# the start of a reference: ${NAME, ${#NAME, ${!NAME, optionally followed by
# an array index [...]; BASH_REMATCH[3] is the index
ENV_FILE_REF_START_RE='^\$\{[!#]?([A-Za-z_][A-Za-z0-9_]*|[0-9]+|[@*#?$!-])(\[([^]]*)\])?'
# ${NAME@op}, ${ARR[@]@op}, ${!NAME@op}: a parameter transformation; @P runs
# the command substitutions in the value of NAME (bash 4.4 and later)
ENV_FILE_TRANSFORMATION_RE="${ENV_FILE_REF_START_RE}@[^}]"
# a plain number: 1, -1, (-1), also with spaces around it
ENV_FILE_NUMBER_RE='^[[:space:]]*(-?[0-9]+|\([[:space:]]*-?[0-9]+[[:space:]]*\))[[:space:]]*$'
# after the name and index of a reference: a substring :offset or
# :offset:length; BASH_REMATCH[1] is the offset, BASH_REMATCH[3] the length
ENV_FILE_SUBSTRING_RE='^:([^:}]*)(:([^}]*))?'

# ${!NAME[@]} and ${!NAME[*]}: the keys of an array
ENV_FILE_KEYS_RE='^\$\{!'"${ENV_FILE_NAME}"'\[[@*]\]\}'

# is_env_file_indirect_ref <text>: true when <text> starts with an indirect
# reference ${!NAME...}, which expands the reference held in NAME, such as
# X[$(cmd)]. Allowed are only the keys of an array, ${!NAME[@]} and ${!NAME[*]}.
function is_env_file_indirect_ref() {
  local text=$1
  [[ ${text} == '${!'* ]] || return 1
  [[ ${text} =~ ${ENV_FILE_KEYS_RE} ]] && return 1
  return 0
}

# is_env_file_old_arithmetic <text>: true when <text> starts with the old
# arithmetic $[...]. Bash evaluates it as arithmetic, which expands the value
# of a variable in it again and runs a $(...) hidden there.
function is_env_file_old_arithmetic() {
  [[ $1 == '$['* ]]
}

# is_env_file_unsafe_arithmetic_ref <text>: true when <text> starts with a
# reference whose array index, substring offset or substring length is not a
# plain number, such as ${X[Y]}, ${X:Y} or ${X:0:Y}. Bash evaluates these as
# arithmetic, which expands the value of Y again and runs a $(...) hidden there.
# Allowed are a plain number (${X[0]}, ${X:1}, ${X:0:3}, ${X: -1}), the index
# @ or * (${X[@]}, ${X[*]}) and the defaults ${X:-v}, ${X:=v}, ${X:+v}, ${X:?v}.
function is_env_file_unsafe_arithmetic_ref() {
  local text=$1 index offset length has_length
  [[ ${text} =~ ${ENV_FILE_REF_START_RE} ]] || return 1
  if [[ -n ${BASH_REMATCH[2]} ]]; then
    index=${BASH_REMATCH[3]}
    [[ ${index} == @ || ${index} == '*' || ${index} =~ ${ENV_FILE_NUMBER_RE} ]] || return 0
  fi

  # ${X:-v}, ${X:=v}, ${X:+v}, ${X:?v} are no substrings
  text=${text:${#BASH_REMATCH[0]}}
  [[ ${text} == :[-=+?]* ]] && return 1
  [[ ${text} =~ ${ENV_FILE_SUBSTRING_RE} ]] || return 1
  offset=${BASH_REMATCH[1]} has_length=${BASH_REMATCH[2]} length=${BASH_REMATCH[3]}
  [[ ${offset} =~ ${ENV_FILE_NUMBER_RE} ]] || return 0
  [[ -z ${has_length} || ${length} =~ ${ENV_FILE_NUMBER_RE} ]] || return 0
  return 1
}

# is_env_file_unsafe_element_index <text>: true when <text> starts with an
# unquoted array element [INDEX]=value whose INDEX is not a plain number, such
# as [Y]=v, [$Y]=v or []=v. In A=( [Y]=v ) bash evaluates the index as
# arithmetic, which expands the value of Y again and runs a $(...) hidden there.
# Bash takes a word as an index assignment only when the ] that closes its
# leading [ is directly followed by = or +=. It pairs nested brackets, as in
# [a[Y]]=v, and nothing else: no quote, backslash or ${...}, so [Y\]=v is one
# too. "[A-Z]", '[x]=y', x[1]=y, [Y]x=v, [1]]=v and [1][Y]=v stay literal.
function is_env_file_unsafe_element_index() {
  local word=${1%%[[:space:]]*} i depth=0
  for (( i = 0; i < ${#word}; i++ )); do
    case ${word:i:1} in
      '[') depth=$((depth + 1)) ;;
      ']') depth=$((depth - 1)); [[ ${depth} -eq 0 ]] && break ;;
    esac
  done
  [[ ${depth} -eq 0 && ( ${word:i+1} == '='* || ${word:i+1} == '+='* ) ]] || return 1
  [[ ${word} =~ ^${ENV_FILE_ELEMENT_INDEX} ]] && return 1
  return 0
}

# has_env_file_unsafe_ref <line>: true when <line> holds, outside single
# quotes, the old arithmetic $[...] (is_env_file_old_arithmetic), a
# parameter transformation, an indirect reference (is_env_file_indirect_ref),
# a reference whose number positions are not plain numbers
# (is_env_file_unsafe_arithmetic_ref) or an array element whose index is not
# a plain number (is_env_file_unsafe_element_index). Each of these holds ${
# or [. $$ is the process id, so a $[...] or ${...} right after it is literal
# text. <line> matches ENV_FILE_LINE_RE or ENV_FILE_ARRAY_RE, so quotes are
# balanced, and an unquoted word starts after unquoted whitespace or the ( of
# an array only.
function has_env_file_unsafe_ref() {
  local line=$1 i char quote="" word_start=""
  [[ ${line} == *'${'* || ${line} == *'['* ]] || return 1

  for (( i = 0; i < ${#line}; i++ )); do
    char=${line:i:1}
    if [[ ${quote} == "'" ]]; then
      [[ ${char} == "'" ]] && quote=""
      continue
    fi
    if [[ -n ${word_start} && ${char} == '[' ]]; then
      is_env_file_unsafe_element_index "${line:i}" && return 0
    fi
    word_start=""
    case ${char} in
      \\) i=$((i + 1)) ;;
      \") if [[ ${quote} == '"' ]]; then quote=""; else quote='"'; fi ;;
      \') [[ -z ${quote} ]] && quote="'" ;;
      \$) if [[ ${line:i+1:1} == '$' ]]; then i=$((i + 1)); continue; fi
          is_env_file_old_arithmetic "${line:i}" && return 0
          [[ ${line:i} =~ ${ENV_FILE_TRANSFORMATION_RE} ]] && return 0
          is_env_file_indirect_ref "${line:i}" && return 0
          is_env_file_unsafe_arithmetic_ref "${line:i}" && return 0 ;;
      '#') [[ -z ${quote} && ${i} -gt 0 && ${line:i-1:1} == [[:space:]] ]] && return 1 ;;
      [[:space:]]|'(') [[ -z ${quote} ]] && word_start=1 ;;
    esac
  done
  return 1
}

# is_env_file_line <line>: true when <line> is allowed in an env file
function is_env_file_line() {
  local line=$1
  [[ ${line} =~ ^[[:space:]]*(#.*)?$ ]] && return 0
  if [[ ${line} =~ ${ENV_FILE_LINE_RE} || ${line} =~ ${ENV_FILE_ARRAY_RE} ]]; then
    has_env_file_unsafe_ref "${line}" && return 1
    return 0
  fi
  return 1
}

# get_depot_dir : prints the absolute path of the depot. A relative DEPOT_PATH
# starts at the current directory (project or instance), an absolute one is
# used as it is (#162).
function get_depot_dir() {
  if [[ ${DEPOT_PATH} == /* ]]; then
    echo "${DEPOT_PATH}"
  else
    echo "$(pwd)/${DEPOT_PATH}"
  fi
}

# check_env_file <file>
# Prints an error naming <file>, the line number and the line for every line
# that is not allowed in an env file, and returns 1 when there is one. Lines of
# apply.env can hold passwords and tokens, so only the variable is named (#163):
# an upper case name in front of "=", anything else could be part of a value.
function check_env_file() {
  local file=$1 line nr=0 invalid=0 shown
  local name_re='^[[:space:]]*(export[[:space:]]+)?([A-Z_][A-Z0-9_]*)='

  while IFS= read -r line || [[ -n ${line} ]]; do
    nr=$((nr + 1))
    is_env_file_line "${line}" && continue
    if [[ ${invalid} -eq 0 ]]; then
      echo_fatal "${file} may only hold assignments and comments (docs/adr/0008-env-files-hold-only-assignments.md):"
    fi
    invalid=1
    shown=${line%$'\r'}
    if [[ ${file##*/} == "apply.env" ]]; then
      shown="(line not shown, it may hold a secret)"
      [[ ${line} =~ ${name_re} ]] && shown="${BASH_REMATCH[2]} (value not shown, it may hold a secret)"
    fi
    echo_error "${file}:${nr}: ${shown}"
  done < "${file}"

  if [[ ${invalid} -eq 1 ]]; then
    echo_error "Allowed: blank lines, comments, NAME=value, export NAME=value and NAME=( ... ) on one line. A value may refer to variables, but runs no commands."
    return 1
  fi
}

# source_build_env <file>
# Checks build.env (check_env_file) and stops the script when it holds anything
# but assignments and comments. Then sources it with nullglob switched off, so
# an unquoted glob such as MY_FOLDERS=( db/* ) expands as it always did (a pattern
# that matches nothing stays as it is), and with errexit, errtrace and pipefail
# switched off; all are restored afterwards. DEBUG set in build.env enables
# xtrace.
function source_build_env() {
  local file=$1
  local shellopts=":${SHELLOPTS}:" nullglob_was_on=""

  check_env_file "${file}" || exit 1
  shopt -q nullglob && nullglob_was_on="yes"

  set +o errexit +o errtrace +o pipefail
  shopt -u nullglob

  # shellcheck source=/dev/null
  source "${file}"

  if [[ ${shellopts} == *:errexit:* ]]; then set -o errexit; fi
  if [[ ${shellopts} == *:errtrace:* ]]; then set -o errtrace; fi
  if [[ ${shellopts} == *:pipefail:* ]]; then set -o pipefail; fi
  if [[ -n ${nullglob_was_on} ]]; then shopt -s nullglob; fi

  enable_debug_xtrace
}

# source_apply_env [file]
# Checks apply.env (default ./apply.env, check_env_file) and stops the script
# when it holds anything but assignments and comments. Then sources it and puts
# back the environment value of every variable the file defines that was in the
# environment at start. Prints the names (never the values) of those variables
# in one line.
function source_apply_env() {
  local file=${1:-./apply.env}
  local name saved names=""

  check_env_file "${file}" || exit 1

  # shellcheck source=/dev/null
  source "${file}"

  for name in $(sed -n -E 's/^[[:space:]]*(export[[:space:]]+)?([A-Za-z_][A-Za-z0-9_]*)=.*/\2/p' "${file}"); do
    if is_from_environment "${name}" && [[ ${names} != *" ${name},"* ]]; then
      saved="DBFLOW_ENV_SAVED_${name}"
      printf -v "${name}" '%s' "${!saved}"
      names="${names} ${name},"
    fi
  done

  # print the line once per run, also when apply.env is sourced again or by a
  # dbFlow script started by this one
  names="${names%,}"
  if [[ -n ${names} ]] && [[ ${names# } != "${DBFLOW_ENV_PRINTED_NAMES:-}" ]]; then
    DBFLOW_ENV_PRINTED_NAMES="${names# }"
    if [[ -n ${DBFLOW_ENV_OWNER_PID:-} ]]; then export DBFLOW_ENV_PRINTED_NAMES; fi
    echo_info "${DBFLOW_ENV_PRINTED_NAMES} <- environment"
  fi
}

# record once per process; reuse the recording of the parent (or of this
# process, when the parent exec'ed this script); any other recording is stale
if [[ ${DBFLOW_ENV_RECORDED_IN:-} != "$$" ]]; then
  if [[ -n ${DBFLOW_ENV_NAMES+x} && -n ${DBFLOW_ENV_OWNER_PID:-} ]] \
     && [[ ${DBFLOW_ENV_OWNER_PID} == "${PPID}" || ${DBFLOW_ENV_OWNER_PID} == "$$" ]]; then
    reuse_environment
  else
    record_environment
  fi
fi


# CI mode: no one is at the keyboard. On when DBFLOW_JENKINS is set or
# stdin is not a terminal. In CI mode no script waits for input.
function is_ci_mode() {
  [[ -n ${DBFLOW_JENKINS:-} ]] || [[ ! -t 0 ]]
}

# ask4admin_user
# Makes sure DB_ADMIN_USER is set. When it is missing, asks for it on the
# terminal (default sys). In CI mode it never asks: it returns 1, which stops callers under errexit.
function ask4admin_user() {
  if [[ -n "${DB_ADMIN_USER:-}" ]]; then
    return 0
  fi

  if is_ci_mode; then
    echo_error "CI mode: no one can enter the admin user here. Set DB_ADMIN_USER (admin, sys, ...) in the environment or in apply.env"
    [[ "$0" = "$BASH_SOURCE" ]] && exit 1 || return 1 # callers run under errexit, so they stop non-zero too
  fi

  read -r -p "Enter username of admin user (admin, sys, ...) [sys]: " DB_ADMIN_USER
  DB_ADMIN_USER=${DB_ADMIN_USER:-"sys"}
}

pass=""
# ask4pwd <prompt> [<variable>]
# Reads a password from the terminal into $pass. In CI mode it never reads
# (not even from stdin): it names <variable> to set and returns 1, which stops callers under errexit.
function ask4pwd() {
  local prompt_text=$1
  local var_name=${2:-}

  if is_ci_mode; then
    pass=""
    echo_error "CI mode: no one can enter a password here. Set ${var_name:-the password variable} in the environment or in apply.env"
    [[ "$0" = "$BASH_SOURCE" ]] && exit 1 || return 1 # callers run under errexit, so they stop non-zero too
  fi

  unset CHARCOUNT
  PROMPT=""
  pass=""

  echo -n -e "${prompt_text}"

  stty -echo

  CHARCOUNT=0
  while IFS= read -p "$PROMPT" -r -s -n 1 CHAR
  do
      # Enter - accept password
      if [[ $CHAR == $'\0' ]] ; then
          break
      fi
      # Backspace
      if [[ $CHAR == $'\177' ]] ; then
          if [[ $CHARCOUNT -gt 0 ]] ; then
              CHARCOUNT=$((CHARCOUNT-1))
              PROMPT=$'\b \b'
              pass="${pass%?}"
          else
              PROMPT=''
          fi
      else
          CHARCOUNT=$((CHARCOUNT+1))
          PROMPT='*'
          pass+="$CHAR"
      fi
  done

  stty echo
  echo
}

function echo_fatal() {
  local prompt_text=$1

  echo -e "${REDB}$prompt_text${NC}"
}

function echo_error() {
  local prompt_text=$1

  echo -e "${RED}$prompt_text${NC}"
}

function echo_success() {
  local prompt_text=$1

  echo -e "${GREEN}$prompt_text${NC}"
}

function echo_info() {
  local prompt_text=$1

  echo -e "${CYAN}$prompt_text${NC}"
}

function echo_warning() {
  local prompt_text=$1

  echo -e "${YELLOW}$prompt_text${NC}"
}

# Agent skills (GLOSSARY.md: Agent skill), installed by setup.sh --agents
# as copies of .dbFlow/docs/agents/skills/<name>/. The agent targets, one
# entry each: "<target> <skills folder> <routing file>".
DBFLOW_AGENT_TARGETS=(
  "claude .claude/skills CLAUDE.md"
  "codex .agents/skills AGENTS.md"
)

# agent_target_skill_dir <target>: prints the skills folder of <target>
# agent_target_routing_file <target>: prints its routing file
function agent_target_skill_dir() { agent_target_field "$1" dir; }
function agent_target_routing_file() { agent_target_field "$1" file; }

# agent_target_field <target> <dir|file>
function agent_target_field() {
  local entry name dir file
  for entry in "${DBFLOW_AGENT_TARGETS[@]}"; do
    read -r name dir file <<< "${entry}"
    if [[ ${name} == "$1" ]]; then
      if [[ $2 == "dir" ]]; then echo "${dir}"; else echo "${file}"; fi
      return 0
    fi
  done
  return 1
}

# the skills folders of every target
DBFLOW_AGENT_SKILL_DIRS=()
for dbflow_agent_target in "${DBFLOW_AGENT_TARGETS[@]}"; do
  DBFLOW_AGENT_SKILL_DIRS+=( "$(agent_target_skill_dir "${dbflow_agent_target%% *}")" )
done
unset dbflow_agent_target

# agent_skill_version <SKILL.md>: prints the dbFlow version the skill carries
# (metadata: dbflow-version in its frontmatter, at any indentation, quoted or
# not), nothing when there is none
function agent_skill_version() {
  sed -n "s/^[[:space:]]*dbflow-version:[[:space:]]*[\"']\{0,1\}\([^\"']*\)[\"']\{0,1\}[[:space:]]*\$/\1/p" "$1" 2>/dev/null | head -n 1
}

# warn_stale_agent_skills: warns on stderr for every installed agent skill
# whose version differs from the submodule's copy. Run from the project root.
function warn_stale_agent_skills() {
  local skill_file dir name current installed

  for skill_file in ./.dbFlow/docs/agents/skills/*/SKILL.md; do
    [[ -f "${skill_file}" ]] || continue
    name=$(basename "$(dirname "${skill_file}")")
    current=$(agent_skill_version "${skill_file}")
    for dir in "${DBFLOW_AGENT_SKILL_DIRS[@]}"; do
      [[ -f "${dir}/${name}/SKILL.md" ]] || continue
      installed=$(agent_skill_version "${dir}/${name}/SKILL.md")
      if [[ "${installed}" != "${current}" ]]; then
        echo_warning "Agent skill ${dir}/${name} is from dbFlow ${installed:-unknown}, this is ${current}: run .dbFlow/setup.sh --agents to refresh it" >&2
      fi
    done
  done
  return 0
}

function echo_debug() {
  local prompt_text=$1

  echo -e "${CYAN}$prompt_text${NC}"
}

# used when admin user is sys
DBA_OPTION=" as sysdba"

# array to hold all pathes to files which have to deployed based on mode and branch
SCAN_PATHES=()

# the folders of rest/ (rest/<schema> in FLEX) whose files build.sh installs,
# in this order; in modules each module is a folder of its own
REST_PATHES=( access/roles access/privileges access/mapping modules )

function define_folders() {
  local l_mode="${1}";
  local undef_branch="_undefined_branch";
  local l_branch="${2:-${undef_branch}}";
  local filtered_pathes=()
  local is_excluded="FALSE"

  # at INIT there is no pretreatment or an evaluation of the table_ddl
  # !: Don't forgett to change documentation when changing these arrays
  if [[ "${l_mode}" == "init" ]]; then
    SCAN_PATHES=( .hooks/pre .hooks/pre/init ddl/init/pre sequences tables indexes/primaries indexes/uniques indexes/defaults constraints/primaries constraints/uniques constraints/foreigns constraints/checks contexts policies sources/types sources/packages sources/functions sources/procedures views mviews sources/triggers tests/packages synonyms/private synonyms/public ddl ddl/base ddl/init dml dml/base dml/init jobs .hooks/post)
  else
    # building pre based on branches
    pres=( ".hooks/pre .hooks/pre/patch ddl/patch/pre_${l_branch}" "dml/patch/pre_${l_branch}" ddl/patch/pre dml/patch/pre )
    post=( "ddl" ddl/base ddl/patch/post dml dml/base dml/patch/post jobs .hooks/post )

    SCAN_PATHES=( ${pres[@]} )
    SCAN_PATHES+=( sequences tables "tables/tables_ddl/${l_branch}" tables/tables_ddl indexes/primaries indexes/uniques indexes/defaults constraints/primaries constraints/uniques constraints/foreigns constraints/checks contexts policies sources/types sources/packages sources/functions sources/procedures views mviews sources/triggers tests/packages synonyms/private synonyms/public )
    SCAN_PATHES+=( ${post[@]} )
  fi

  # filter excluded paths (exact match)
  if [[ -n ${EXCLUDE_SCAN_DB_PATHES+x} ]] && [[ ${#EXCLUDE_SCAN_DB_PATHES[@]} -gt 0 ]]; then
    filtered_pathes=()
    for scan_path in "${SCAN_PATHES[@]}"
    do
      is_excluded="FALSE"

      for exclude_path in "${EXCLUDE_SCAN_DB_PATHES[@]}"
      do
        if [[ "${scan_path}" == "${exclude_path}" ]]; then
          is_excluded="TRUE"
          break
        fi
      done

      if [[ "${is_excluded}" == "FALSE" ]]; then
        filtered_pathes+=( "${scan_path}" )
      fi
    done

    SCAN_PATHES=( "${filtered_pathes[@]}" )
  fi
}



# Prints the DBFLOW_<schema>_PWD that get_connect_string connects this
# folder's schema with, or nothing when it connects with DB_APP_PWD instead.
# The schema is the folder name without a leading "<number>_" sort prefix.
#########################################
function get_schema_pwd() {
  local dbschema
  dbschema=$(get_schema_from_folder_name "$1")

  # SINGLE: the schema folder is only a label. Connect as DB_APP_USER and
  # use the schema password only when DB_APP_USER is empty (docs/adr/0007).
  if [[ ${PROJECT_MODE:-} == "SINGLE" && -n ${DB_APP_USER:-} ]]; then
    return 0
  fi

  # optional schema password: DBFLOW_<dbschema>_PWD
  local dyn_schema_pwd="DBFLOW_${dbschema}_PWD"
  echo "${!dyn_schema_pwd:-}"
}

# Prints the user/password@tns that run_sql_file and run_sql_block connect
# this folder's schema with: directly as the schema when it has a
# DBFLOW_<schema>_PWD (see get_schema_pwd), else as DB_APP_USER, through proxy
# authentication when the schema differs from DB_APP_USER (MULTI/FLEX).
#########################################
function get_connect_string() {
  local dbfolder=$1
  local dbschema
  dbschema=$(get_schema_from_folder_name "${dbfolder}")
  local schema_pwd
  schema_pwd=$(get_schema_pwd "${dbfolder}")

  # keep this branch before the SINGLE one: get_schema_pwd already decides
  # when SINGLE may use the schema password (docs/adr/0007)
  if [[ -n ${schema_pwd} ]]; then
    # a schema password connects directly as that schema
    echo "${dbschema}/${schema_pwd}@${DB_TNS}"
  elif [[ ${PROJECT_MODE:-} == "SINGLE" ]]; then
    echo "${DB_APP_USER}/${DB_APP_PWD}@${DB_TNS}"
  elif [[ ${DB_APP_USER} != "${dbschema}" ]]; then
    # MULTI/FLEX: proxy authentication when the schema differs from DB_APP_USER
    echo "${DB_APP_USER}[${dbschema}]/${DB_APP_PWD}@${DB_TNS}"
  else
    echo "${DB_APP_USER}/${DB_APP_PWD}@${DB_TNS}"
  fi
}

# FLEX: prints the connection key of an APEX app folder,
# apex/<connection>/<workspace>/<app> -> <connection>.
#########################################
function get_apex_connection_from_app_path() {
  basename "$(dirname "$(dirname "$1")")"
}

# FLEX: prints the schema of a REST folder, rest/<schema> -> <schema>.
#########################################
function get_rest_schema_from_folder() {
  basename "$1"
}

# Returns 0 when a schema being deployed connects with DB_APP_PWD, that is
# when one of them has no DBFLOW_<schema>_PWD that get_connect_string uses.
# Besides the schema folders this covers every schema under db/ (DBSCHEMAS,
# which hook files run in, also in MULTI/SINGLE where DBFOLDERS is only
# DATA/LOGIC/APP), the schemas apply.sh connects to for APEX, changelog and
# release notes when they are configured, and in FLEX the apex/<connection>/
# and rest/<schema>/ folders of the current dir.
#########################################
function needs_db_app_pwd() {
  local -a targets=( "${DBFOLDERS[@]}" "${DBSCHEMAS[@]}" )
  local target d
  # REST_APP_SCHEMA is left out: apply.sh uses it only with CONN_MODE=REST
  for target in "${APP_SCHEMA:-}" "${CHANGELOG_SCHEMA:-}" "${RELEASENOTES_SCHEMA:-}"; do
    [[ -z ${target} ]] || targets+=( "${target}" )
  done

  if [[ ${PROJECT_MODE:-} == "FLEX" ]]; then
    if [[ -d apex ]]; then
      while IFS= read -r d; do
        targets+=( "$(get_apex_connection_from_app_path "${d}")" )
      done < <(find apex -maxdepth 3 -mindepth 3 -type d)
    fi
    if [[ -d rest ]]; then
      while IFS= read -r d; do
        targets+=( "$(get_rest_schema_from_folder "${d}")" )
      done < <(find rest -maxdepth 1 -mindepth 1 -type d)
    fi
  fi

  # nothing known to deploy: keep asking, as before
  [[ ${#targets[@]} -gt 0 ]] || return 0

  for target in "${targets[@]}"; do
    [[ -n $(get_schema_pwd "${target}") ]] || return 0
  done
  return 1
}

# Over SQLNET, asks for DB_APP_PWD (or stops in CI mode) when it is empty
# and a schema being deployed connects with it (issue #54).
#########################################
function read_db_pass() {
  if [[ "${CONN_MODE}" == "SQLNET" ]]; then
    if [[ -n "${DB_APP_PWD:-}" ]]; then
      timelog "Password has already been set"
    elif ! needs_db_app_pwd; then
      timelog "Every schema being deployed has its own DBFLOW_<schema>_PWD, DB_APP_PWD is not needed"
    else
      ask4pwd "Enter Password for deployment user ${DB_APP_USER} on ${DB_TNS}: " DB_APP_PWD
      DB_APP_PWD=${pass}
    fi
  fi
}

# Preflight for SINGLE over SQLNET (see docs/adr/0007): the schema folder is
# only a label. When it differs from DB_APP_USER and DB_APP_USER may still
# connect through to a user of that name (user_proxies), this is a leftover
# 3.3.x proxy setup, which would now deploy into DB_APP_USER's own schema.
# Stop with exit 2 in that case. A user of that name without a proxy grant
# (e.g. the schema of another checkout) does not stop the run.
#########################################
function check_single_folder_is_label() {
  local dbfolder=$1

  if [[ ${PROJECT_MODE:-} != "SINGLE" || ${CONN_MODE:-SQLNET} != "SQLNET" ]]; then
    return 0
  fi

  local upper_schema
  upper_schema=$(toUpperCase "$(get_schema_from_folder_name "${dbfolder}")")
  local upper_app_user
  upper_app_user=$(toUpperCase "${DB_APP_USER:-}")

  if [[ -z ${upper_schema} || -z ${upper_app_user} || ${upper_schema} == "${upper_app_user}" ]]; then
    return 0
  fi

  # escape single quotes for the SQL string literal
  local q="'"
  local sql_schema=${upper_schema//${q}/${q}${q}}

  local sql_output
  local sql_rc=0
  sql_output=$(${SQLCLI} -S -L "$(get_connect_string "${dbfolder}")" <<EOF
set heading off feedback off pagesize 0
select 'DBFLOW_PROXY_COUNT:'||count(*) from user_proxies where client = '${sql_schema}';
exit
EOF
) || sql_rc=$?

  if [[ ${sql_rc} -ne 0 || ${sql_output} != *"DBFLOW_PROXY_COUNT:"* ]]; then
    echo_fatal "Error to connect as ${DB_APP_USER} on ${DB_TNS} (needed to check user_proxies for ${upper_schema})"
    echo_error "${sql_output}"
    exit 2
  fi

  if [[ ${sql_output} != *"DBFLOW_PROXY_COUNT:0"* ]]; then
    echo_fatal "PROJECT_MODE=SINGLE: schema folder '${dbfolder}' differs from DB_APP_USER '${DB_APP_USER}', and ${DB_APP_USER} may still connect through to ${upper_schema} (3.3.x proxy setup)."
    echo_error "dbFlow connects as DB_APP_USER in SINGLE mode and would deploy into ${DB_APP_USER}, not into ${upper_schema}."
    echo_error "Set DB_APP_USER to the schema owner (${upper_schema}), switch to PROJECT_MODE=MULTI to keep proxy authentication, or revoke the grant (alter user ${upper_schema} revoke connect through ${DB_APP_USER})."
    exit 2
  fi
}

function toLowerCase() {
  echo "${1}" | tr '[:upper:]' '[:lower:]'
}

function toUpperCase() {
  echo "${1}" | tr '[:lower:]' '[:upper:]'
}

#some env settings SQLCL needs
export NLS_LANG="GERMAN_GERMANY.AL32UTF8"
export NLS_DATE_FORMAT="DD.MM.YYYY HH24:MI:SS"
export JAVA_TOOL_OPTIONS="-Duser.language=en -Duser.region=US -Dfile.encoding=UTF-8"
# byte-order collation, so sort gives the same file order on every machine
# (docs/adr/0003). LC_ALL would override LC_COLLATE, so it is unset; a set
# LANG is kept, otherwise LC_ALL's value becomes LANG, otherwise C.UTF-8
if [[ -z "${LANG:-}" && -n "${LC_ALL:-}" ]]; then
  LANG="${LC_ALL}"
fi
unset LC_ALL
export LANG="${LANG:-C.UTF-8}"
export LC_COLLATE=C
case $(uname | tr '[:upper:]' '[:lower:]') in
mingw64_nt-10*)
  chcp.com 65001 > /dev/null 2>&1
;;
esac

## Logging
failure="failure"
success="success"
warning="warning"
info="info"
grayed="grayed"

timelog () {
  local text=${1:-""}
  local type=${2:-""}

  case "$type" in
    "${failure}")
      color=${RED}
      reset=${NC}
      ;;
    "${success}")
      color=${GREEN}
      reset=${NC}
      ;;
    "${warning}")
      color=${YELLOW}
      reset=${NC}
      ;;
    "${info}")
      color=${CYAN}
      reset=${NC}
      ;;
    "${grayed}")
      color=${LWHITE}
      reset=${NC}
      ;;
    *)
      color=${WHITE}
      reset=${NC}
  esac

  LOGTIME=`date "+%Y-%m-%d %H:%M:%S"`
  echo -e "${LWHITE}$LOGTIME${NC}: ${color}${text}${reset}";
}


function check_admin_connection() {
  sql_output=`${SQLCLI} -S -L "${DB_ADMIN_USER}/${DB_ADMIN_PWD}@${DB_TNS}${DBA_OPTION}" <<EOF
  select 'connected as '||user t from dual;
  exit
EOF
` || true

  if [[ $sql_output == *"connected as"* ]]; then
    timelog "Connection as ${DB_ADMIN_USER} is working" ${success}
  else
    echo_fatal "Error to connect as ${DB_ADMIN_USER}@${DB_TNS}${DBA_OPTION}"
    echo_error "${sql_output}"
    exit 2
  fi
}

function rest_curl() {
  # The arguments of every request. --compressed sends accept-encoding and
  # decodes the answer: Akamai in front of oracleapex.com answers a request
  # without accept-encoding with 403 (#144)
  local -a curl_args=( --compressed )
  local -a proxy_args=()
  local -a browser_args=(
    --header "user-agent: Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/148.0.0.0 Safari/537.36"
    --header "accept-language: en-US,en;q=0.9"
    --header "sec-fetch-dest: document"
    --header "sec-fetch-mode: navigate"
    --header "sec-fetch-site: none"
    --header "sec-fetch-user: ?1"
  )

  if [[ -n "${REST_PROXY:-}" ]]; then
    proxy_args=( --proxy "${REST_PROXY}" )
  fi

  # Secret headers (Authorization, x-dbflow-token) go to curl as a config on
  # stdin (--config -), never as arguments: the process list shows arguments.
  # A line break would end the config line and start another directive, so a
  # secret header holding one is refused.
  local -a args=() secret_headers=()
  local header lower
  while [[ $# -gt 0 ]]; do
    if [[ "$1" == "--header" || "$1" == "-H" ]] && [[ $# -gt 1 ]]; then
      header="$2"
      lower=$(toLowerCase "${header}")
      if [[ "${lower}" == authorization:* ]] || [[ "${lower}" == x-dbflow-token:* ]]; then
        if [[ "${header}" == *$'\n'* ]] || [[ "${header}" == *$'\r'* ]]; then
          echo_error "The ${header%%:*} header holds a line break: check REST_CLIENT_TOKEN, REST_OAUTH_BASIC_B64 and the access token"
          return 1
        fi
        header="${header//\\/\\\\}"
        header="${header//\"/\\\"}"
        secret_headers+=( "header = \"${header}\"" )
      else
        args+=( "$1" "$2" )
      fi
      shift 2
    else
      args+=( "$1" )
      shift
    fi
  done

  if [[ ${#secret_headers[@]} -gt 0 ]]; then
    printf '%s\n' "${secret_headers[@]}" | curl --config - "${curl_args[@]}" ${proxy_args[@]+"${proxy_args[@]}"} "${browser_args[@]}" ${args[@]+"${args[@]}"}
  else
    curl "${curl_args[@]}" ${proxy_args[@]+"${proxy_args[@]}"} "${browser_args[@]}" ${args[@]+"${args[@]}"}
  fi
}

# Succeeds when the REST URLs may be used: every URL dbFlow calls
# (REST_SQL_URL, and REST_OAUTH_TOKEN_URL with OAuth, see rest_uses_oauth)
# is https://, or REST_ALLOW_HTTP is TRUE (case ignored). http:// sends the
# credentials in clear text, so it is refused by default, localhost too.
# Prints an error naming REST_ALLOW_HTTP for every refused URL.
function check_rest_urls_allowed() {
  local name url refused=0
  local -a names=( REST_SQL_URL )
  if [[ "$(toUpperCase "${REST_ALLOW_HTTP:-FALSE}")" == "TRUE" ]]; then
    return 0
  fi
  rest_uses_oauth && names+=( REST_OAUTH_TOKEN_URL )

  for name in "${names[@]}"; do
    url="${!name:-}"
    if [[ "$(toLowerCase "${url}")" == http://* ]]; then
      echo_error "${name} uses http://, which sends the credentials unencrypted: use https://, or set REST_ALLOW_HTTP=TRUE (apply.env or environment) to allow http://"
      refused=1
    fi
  done
  return ${refused}
}

# The minimum API level of rest_compile this dbFlow needs; any higher level
# is accepted (docs/adr/0005, "Client contract" in
# scripts/setup/rest_compile/readme.md). It covers every REST call.
REST_API_LEVEL_MIN=4

# Succeeds when REST mode uses OAuth. The rule of the setup wizard, for every
# REST code path: the value ignores case, only FALSE turns OAuth off, anything
# else keeps it on, and unset or empty means TRUE (the default).
# $1: the REST_USES_OAUTH value to use (default: REST_USES_OAUTH)
function rest_uses_oauth() {
  local uses_oauth="${1:-${REST_USES_OAUTH:-TRUE}}"
  [[ "$(echo "${uses_oauth}" | tr '[:lower:]' '[:upper:]')" != "FALSE" ]]
}

# The rest_compile install script for the project's mode: install.sql with
# OAuth (see rest_uses_oauth), install_no_oauth.sql without.
# $1: the REST_USES_OAUTH value to use (default: REST_USES_OAUTH)
function rest_compile_install_script() {
  if rest_uses_oauth "${1:-}"; then
    echo "install.sql"
  else
    echo "install_no_oauth.sql"
  fi
}

# The install script of the other mode, the one a project must not hold.
# $1: the REST_USES_OAUTH value to use (default: REST_USES_OAUTH)
function rest_compile_other_install_script() {
  if rest_uses_oauth "${1:-}"; then
    echo "install_no_oauth.sql"
  else
    echo "install.sql"
  fi
}

# Prints the c_version of a rest_compile install script (empty when none).
function rest_compile_c_version_of() {
  sed -n "s/^[[:space:]]*c_version[[:space:]]*constant[^']*'\([^']*\)'.*/\1/p" "$1" 2>/dev/null | head -n 1
}

# Prints the api_level of a GET compile answer, 0 when it has none (an
# installation older than 1.1.0) or is no JSON.
function rest_api_level_of() {
  local json_response="$1"
  local level=""

  if command -v jq >/dev/null 2>&1; then
    level=$(jq -r '.api_level // 0' <<< "${json_response}" 2>/dev/null) || level=""
  else
    level=$(echo "${json_response}" | tr -d '\r\n' | sed -n 's/.*"api_level"[[:space:]]*:[[:space:]]*\([0-9][0-9]*\).*/\1/p')
  fi

  [[ "${level}" =~ ^[0-9]+$ ]] || level=0
  echo "${level}"
}

# Asks GET compile (the health check) with the given curl arguments
# (credentials) and stops the run (exit 2) when the server rejects the
# credentials (HTTP 401/403), reports an API level below
# REST_API_LEVEL_MIN, or answers anything else but success:true.
function check_rest_compile_info() {
  local rest_output http_code curl_rc
  local install_script
  install_script="db/_setup/rest_compile/$(rest_compile_install_script)"

  # "|| curl_rc=$?": a failing curl must reach the message below, not errexit
  curl_rc=0
  rest_output=$(rest_curl "$@" --write-out '\n%{http_code}' "${REST_SQL_URL}/compile" 2>&1) || curl_rc=$?
  http_code="${rest_output##*$'\n'}"
  if [[ "${http_code}" =~ ^[0-9][0-9][0-9]$ ]]; then
    rest_output="${rest_output%$'\n'*}"
  else
    http_code=""
  fi

  if [[ ${curl_rc} -ne 0 ]]; then
    echo_fatal "Error with REST connection to ${REST_SQL_URL} (curl exit code ${curl_rc})"
    echo_error "${rest_output}"
    exit 2
  fi

  if [[ "${http_code}" == "401" ]] || [[ "${http_code}" == "403" ]]; then
    echo_fatal "REST server ${REST_SQL_URL} rejected the credentials (HTTP ${http_code})"
    if rest_uses_oauth; then
      echo_error "Check REST_OAUTH_BASIC_B64 (the OAuth client), REST_OAUTH_TOKEN_URL and REST_CLIENT_TOKEN (x-dbflow-token) in apply.env or the environment"
    else
      echo_error "Check REST_CLIENT_TOKEN (x-dbflow-token) in apply.env or the environment, and REST_USES_OAUTH=FALSE matches the installation (install_no_oauth.sql)"
    fi
    [[ -z "${rest_output}" ]] || echo_error "${rest_output}"
    exit 2
  fi

  if ! echo "${rest_output}" | grep -q '"success"[[:space:]]*:[[:space:]]*true'; then
    echo_fatal "Error with REST connection to ${REST_SQL_URL}${http_code:+ (HTTP ${http_code})}"
    echo_error "${rest_output}"
    exit 2
  fi

  local api_level
  api_level=$(rest_api_level_of "${rest_output}")
  if [[ ${api_level} -lt ${REST_API_LEVEL_MIN} ]]; then
    echo_fatal "rest_compile on ${REST_SQL_URL} reports api_level ${api_level}, this dbFlow needs api_level ${REST_API_LEVEL_MIN} or higher"
    echo_error "Upgrade rest_compile: run ${install_script} again in the target schema (SQL Workshop)."
    echo_error "Refresh that copy from the dbFlow submodule first with: .dbFlow/setup.sh --refresh-rest-setup"
    exit 2
  fi

  timelog "REST connection to ${REST_SQL_URL} is working (rest_compile api_level ${api_level})" ${success}
  REST_COMPILE_INFO_CHECKED="YES"
}

# set once GET compile answered with a sufficient API level: asked only once per run
REST_COMPILE_INFO_CHECKED="NO"

function check_connection() {
  if [[ "${CONN_MODE}" == "REST" ]] && [[ -n "${REST_SQL_URL}" ]]; then
    [[ "${REST_COMPILE_INFO_CHECKED}" == "NO" ]] || return 0
    local -a rest_curl_args=( -sS -X GET )

    if rest_uses_oauth; then
      if ! command -v jq >/dev/null 2>&1; then
        echo_fatal "REST OAuth requires jq to parse token response"
        exit 2
      fi

      if [[ -z "${REST_OAUTH_TOKEN_URL:-}" ]] || [[ -z "${REST_OAUTH_BASIC_B64:-}" ]]; then
        echo_fatal "Missing REST OAuth config (REST_OAUTH_TOKEN_URL, REST_OAUTH_BASIC_B64)"
        exit 2
      fi

      token_response=$(rest_curl -sS \
        --header "Authorization: Basic ${REST_OAUTH_BASIC_B64}" \
        --data "grant_type=client_credentials" \
        "${REST_OAUTH_TOKEN_URL}")
      token_rc=$?

      if [[ ${token_rc} -ne 0 ]]; then
        echo_fatal "Error getting OAuth token from ${REST_OAUTH_TOKEN_URL}"
        echo_error "${token_response}"
        exit 2
      fi

      access_token=$(jq -r '.access_token // empty' <<< "${token_response}" 2>/dev/null)
      if [[ -z "${access_token}" ]]; then
        echo_fatal "OAuth token response does not contain access_token"
        echo_error "${token_response}"
        exit 2
      fi

      rest_curl_args+=( --header "Authorization: Bearer ${access_token}" )
    fi

    if [[ -n "${REST_CLIENT_TOKEN:-}" ]]; then
      rest_curl_args+=( --header "x-dbflow-token: ${REST_CLIENT_TOKEN}" )
    fi

    check_rest_compile_info "${rest_curl_args[@]}"
  else
    local CONN_STR="$(get_connect_string "${1}")"

    # the terminator must start in the first column, or the here-document runs on to the end of the command substitution (#139)
    sql_output=$(${SQLCLI} -S -L "${CONN_STR}" <<EOF
select 'connected to schema '||user t from dual;
exit
EOF
) || true

    if [[ $sql_output == *"connected to"* ]]; then
      echo_success "Connection to schema ${1} is working"
    else
      echo_fatal "Error to connect to schema ${1}"
      echo_error "${sql_output}"
      exit 2
    fi

  fi
}

function get_schema_from_folder_name() {
  local dbfolder=$1
  local dbschema=$dbfolder
  local firstpart=${dbfolder%%_*}

  # when dbfolder starts with a number and underscore
  # then remove it, cause this is for sorting
  if [[ $firstpart =~ $NUMBERPATTERN ]]; then
    dbschema=${dbfolder/$firstpart"_"/""}
  fi

  echo "${dbschema}"
}

function get_schema_from_file_name() {
  local fname=$1
  local schema="_"
  # loof through dbschemas and check if file contains schema
  for s in "${DBSCHEMAS[@]}"
  do
    if [[ ${fname} == *${s}* ]]; then
      schema=$s
      break
    fi
  done
  echo "${schema}"
}


# define_folders_and_schemas [dir]
# Sets DBFOLDERS, DBSCHEMAS and SCHEMAS for the project in <dir> (default .).
# In FLEX they come from the folders below <dir>/db, otherwise from the
# *_SCHEMA settings. They hold bare names: a caller whose <dir> is not the
# current directory puts <dir>/db/ in front itself.
function define_folders_and_schemas() {
  local dir=${1:-.}
  DBFOLDERS=()
  DBSCHEMAS=()
  if [[ -d "${dir}/db" ]]; then
    for d in $(find "${dir}/db" -maxdepth 1 -mindepth 1 -type d | sort -f)
    do
      folder=$(basename "${d}")
      if [[ ${folder} != "_setup" ]] && [[ ${folder} != ".hooks" ]]; then
        DBFOLDERS+=( ${folder} )
        DBSCHEMAS+=( $(get_schema_from_folder_name "${folder}") )
      fi
    done
  fi

  if [[ -n "${PROJECT_MODE}" && ${PROJECT_MODE} == "FLEX" ]]; then
    SCHEMAS=(${DBSCHEMAS[@]})
  else
    # get distinct values of array
    ALL_SCHEMAS=( "${DATA_SCHEMA}" "${LOGIC_SCHEMA}" "${APP_SCHEMA}" )
    SCHEMAS=($(printf "%s\n" "${ALL_SCHEMAS[@]}" | sort -u))

    # if length is equal than ALL_SCHEMAS, otherwise distinct
    if [[ ${#SCHEMAS[@]} == ${#ALL_SCHEMAS[@]} ]]; then
      SCHEMAS=(${ALL_SCHEMAS[@]})
    fi

    # When in Single or Multi Mode, Folders have to name as Schemas
    DBFOLDERS=(${SCHEMAS[@]})
  fi
}

function write_line_if_not_exists () {
  local line=$1
  local file=$2

  if  grep -qxF "$line" "$file" ; then
    : # echo "$line exists in $file"
  else
    echo "$line" >> "$file"
  fi
}

# Copies the .hooks folder of each given schema (db/<schema>/.hooks) and the
# project-wide .hooks folder from sourcepath into targetpath, keeping their
# relative paths, as the patch build needs them.
#   copy_hooks <sourcepath> <targetpath> <schema>...
function copy_hooks() {
  local sourcepath=$1
  local targetpath=$2
  shift 2
  local schema hooks_folder
  local hook_folders=()

  for schema in "$@"
  do
    hook_folders+=("${sourcepath}/db/${schema}/.hooks")
  done
  hook_folders+=("${sourcepath}/.hooks")

  # a missing .hooks folder is skipped, on every platform (#129)
  for hooks_folder in "${hook_folders[@]}"
  do
    if [[ -d "${hooks_folder}" ]]; then
      if [[ $(uname) == "Darwin" ]]; then
        rsync -Rr "${hooks_folder}" "${targetpath}"
      else
        cp --parents -Rf "${hooks_folder}" "${targetpath}"
      fi
    fi
  done
}

create_merged_report_file() {
  local source_file=$1
  local template_file=$2
  local output_file=$3
  local base64_file=${source_file}.base64.txt

  # gen base64 from input
  if [[ $(uname) == "Darwin" ]]; then
    openssl base64 -in "${source_file}" -out "${base64_file}"
  else
    base64 -w 1000 "${source_file}" > "${base64_file}"
  fi

  ## write the output sql
  echo "set serveroutput on" > "${output_file}"
  echo "declare" >> "${output_file}"
  echo "  l_b64         clob;" >> "${output_file}"
  echo "  l_bin         blob;" >> "${output_file}"
  echo "  l_file_name   varchar2(2000) := '${source_file}';  " >> "${output_file}"
  echo "" >> "${output_file}"
  echo "  gc_red           varchar2(7) := chr(27) || '[31m';" >> "${output_file}"
  echo "  gc_green         varchar2(7) := chr(27) || '[32m';" >> "${output_file}"
  echo "  gc_yellow        varchar2(7) := chr(27) || '[33m';" >> "${output_file}"
  echo "  gc_blue          varchar2(7) := chr(27) || '[34m';" >> "${output_file}"
  echo "  gc_cyan          varchar2(7) := chr(27) || '[36m';" >> "${output_file}"
  echo "  gc_reset         varchar2(7) := chr(27) || '[0m';" >> "${output_file}"
  echo "" >> "${output_file}"

  echo "begin" >> "${output_file}"
  echo "  dbms_lob.createtemporary(l_b64, true, dbms_lob.session);" >> "${output_file}"
  echo  >> "${output_file}"
  while IFS= read -r line
  do
    echo "  dbms_lob.append(l_b64, '$line');" >> "${output_file}"
  done < "${base64_file}"

  echo >> "${output_file}"
  echo "  l_bin := apex_web_service.clobbase642blob(l_b64);" >> "${output_file}"
  echo >> "${output_file}"

  echo "-------------" >> "${output_file}"
  cat "${template_file}" >> "${output_file}"
  echo "-------------" >> "${output_file}"

  echo "  commit;" >> "${output_file}"
  echo "exception" >> "${output_file}"
  echo "  when others then" >> "${output_file}"
  echo "    dbms_output.put_line(gc_red||sqlerrm || gc_reset);" >> "${output_file}"
  echo "    raise;" >> "${output_file}"

  echo "end;" >> "${output_file}"
  echo "/" >> "${output_file}"
  echo >> "${output_file}"

  rm "${base64_file}"
}

getopts_long() {
    : "${1:?Missing required parameter -- long optspec}"
    : "${2:?Missing required parameter -- variable name}"

    local optspec_short="${1%% *}-:"
    local optspec_long="${1#* }"
    local optvar="${2}"

    shift 2

    if [[ "${#}" == 0 ]]; then
        local args=()
        while [[ ${#BASH_ARGV[@]} -gt ${#args[@]} ]]; do
            local index=$(( ${#BASH_ARGV[@]} - ${#args[@]} - 1 ))
            args[${#args[@]}]="${BASH_ARGV[${index}]}"
        done
        set -- "${args[@]}"
    fi

    builtin getopts "${optspec_short}" "${optvar}" "${@}" || return 1
    [[ "${!optvar}" == '-' ]] || return 0

    printf -v "${optvar}" "%s" "${OPTARG%%=*}"

    if [[ "${optspec_long}" =~ (^|[[:space:]])${!optvar}:([[:space:]]|$) ]]; then
        OPTARG="${OPTARG#${!optvar}}"
        OPTARG="${OPTARG#=}"

        # Missing argument
        if [[ -z "${OPTARG}" ]]; then
            OPTARG="${!OPTIND}" && OPTIND=$(( OPTIND + 1 ))
            [[ -z "${OPTARG}" ]] || return 0

            if [[ "${optspec_short:0:1}" == ':' ]]; then
                OPTARG="${!optvar}" && printf -v "${optvar}" ':'
            else
                [[ "${OPTERR}" == 0 ]] || \
                    echo_error "${0}: option requires an argument -- ${!optvar}" >&2
                unset OPTARG && printf -v "${optvar}" '?'
            fi
        fi
    elif [[ "${optspec_long}" =~ (^|[[:space:]])${!optvar}([[:space:]]|$) ]]; then
        unset OPTARG
    else
        # Invalid option
        if [[ "${optspec_short:0:1}" == ':' ]]; then
            OPTARG="${!optvar}"
        else
            [[ "${OPTERR}" == 0 ]] || echo_error "${0}: illegal option -- ${!optvar}" >&2
            unset OPTARG
        fi
        printf -v "${optvar}" '?'
    fi
}

rem_trailing_slash() {
    echo "$1" | sed 's/\/*$//g'
}

force_trailing_slash() {
    echo "$(rem_trailing_slash "$1")/"
}

exists_in_list() {
  LIST=$1
  DELIMITER=$2
  VALUE=$3
  [[ "$LIST" =~ ($DELIMITER|^)$VALUE($DELIMITER|$) ]]
}


# encode_pwd <value>: prints value as base64 on one line, without a trailing
# newline. The encoded text is the value plus a newline, as older versions
# wrote it with `echo <value> | base64`; printf keeps a value like -n or one
# with backslashes intact. tr removes the line breaks GNU base64 inserts after
# 76 characters (BSD base64 does not wrap) and the final one.
function encode_pwd() {
  printf '%s\n' "$1" | base64 | tr -d '\n'
}

# rewrite_file <file> <sed-expr>: runs sed <sed-expr> over <file> and replaces
# <file> with the result. Only a successful sed replaces it: on failure <file>
# stays as it is, <file>.tmp is removed and it returns non-zero, so callers
# under errexit stop. Works with GNU and BSD sed (no sed -i).
function rewrite_file() {
  local file=$1
  local expr=$2
  local tmp_file="${file}.tmp"

  # cp -p first: the new file keeps the mode of the old one (apply.env: 600)
  if cp -p "${file}" "${tmp_file}" 2>/dev/null && sed -e "${expr}" "${file}" > "${tmp_file}" && mv "${tmp_file}" "${file}"; then
    return 0
  fi

  rm -f "${tmp_file}"
  return 1
}

# decode_or_write_back_pwd <name>: a value starting with ! is base64 encoded
# and gets decoded; any other non-empty value is written back to ./apply.env
# encoded, unless it came from the environment.
# apply_env_value_refers_to_variable <name>
# Returns 0 when the last line of ./apply.env assigning <name> holds a $ outside
# single quotes: its value refers to a variable (DB_APP_PWD=${CI_SECRET}) and
# may come from the environment, so it is never written back.
function apply_env_value_refers_to_variable() {
  local name=$1 line found="" value

  [[ -f ./apply.env ]] || return 1
  while IFS= read -r line || [[ -n ${line} ]]; do
    [[ ${line} =~ ${ENV_FILE_ASSIGN} && ${BASH_REMATCH[2]} == "${name}" ]] && found=${line}
  done < ./apply.env
  value=${found#*=}
  [[ ${value} == \'* ]] && return 1
  [[ ${value} == *\$* ]]
}

function decode_or_write_back_pwd() {
  local var=$1
  local var_content="${!var}"
  local pwd_enc

  if [[ $var_content == !* ]]; then
    printf -v "${var}" '%s' "$(echo "${var_content:1}" | base64 --decode)"
  elif [[ -n $var_content ]] && ! is_from_environment "${var}" \
       && ! apply_env_value_refers_to_variable "${var}"; then
    pwd_enc=$(encode_pwd "${var_content}")

    # sed delimiter |: the base64 alphabet contains / but not |, so the
    # encoded value can not end the s command early.
    # A failing write keeps apply.env as it is, removes apply.env.tmp and
    # only warns: the password is already in memory, the run can go on.
    if ! rewrite_file "./apply.env" "/^$var=/s|=.*|=\"\!$pwd_enc\"|"; then
      echo_warning "Could not write ${var} encoded back to apply.env, it stays in plain text"
    fi
  fi
}

function validate_passes() {
  local var

  # DB_APP_PWD, DB_ADMIN_PWD and all vars with pattern "DBFLOW_..._PWD",
  # but not the saved environment values of record_environment
  for var in DB_APP_PWD DB_ADMIN_PWD $(compgen -A variable | grep '^DBFLOW_.*_PWD$' | grep -v '^DBFLOW_ENV_SAVED_'); do
    decode_or_write_back_pwd "${var}"
  done
}

function check_remind_me() {
  if [[ -n "${REMIND_ME}" ]]; then
    if is_ci_mode; then
      echo_warning "Remind me detected (CI mode, continuing) - ${REMIND_ME}"
      return 0
    fi

    read -r -p "$(echo -e "${BORANGE}Remind me detected${NC} - ${REMIND_ME} -> Proceed? (y/n)" ) " -n 1

    echo    # (optional) move to a new line
    if [[ ! $REPLY =~ ^[Yy]$ ]]; then
      [[ "$0" = "$BASH_SOURCE" ]] && exit 1 || return 1 # handle exits from shell or function but don't exit interactive shell
    fi

  fi
}
