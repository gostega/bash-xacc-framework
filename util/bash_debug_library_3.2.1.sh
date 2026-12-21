#!/bin/bash

##
# Name:         Bash Debug Library
# Description:  for assisting debugging advanced scripts
# Version:      3.2.1
# Maintainance: https://github.com/gostega/bash-debug-library
# Author:       James Tuson
# Contributors:
#
# ## USAGE
#
# # Adding to your own script:
#  1. source the bash_debug_library.sh at the top of your script (see demo.sh for an example).
#     Tip: the bash_log_library will already source the debug library from the current folder, if present, so no need to do it twice.
#  2. Call "BashDebug" as the first line in each of your functions (it will work outside of functions but won't be as meaningful)
#     Note: if you want your script not to throw "BashDebug: command not found" errors when running without the debug library present,
#           copy the FunctionExists function and use this line:
#     FunctionExists "BashDebug" && BashDebug (or: declare -F "BashDebug" > /dev/null && BashDebug)
#
# # Using from parent script/end user perspective:
#   ENV_DEBUGMODE:
#       Set your desired default debugmode (optional)
#       ALL       will print everything 'PrintTable', 'SimpleStackTrace' and 'DetailedStackTrace' - very verbose
#       HIGH      prints both detailed and simple stack trace
#       DETAIL    prints only detailed stack trace (function tree). 'lite' mode is not invoked when in 'detail' because they mostly overlap.
#       SIMPLE    prints lite mode + only simple stack trace
#       LITE      prints a single line with function name + any args received. Useful for seeing entries and exits from functions (place a BashDebug call at the start and end of each function).
#   ENV_DEBUGLEVEL:
#       Set your desired default debug verbosity (optional)
#       debug1    default.
#       debug2
#       debug3
#       debug4-7  extremely verbose. reveals inner workings of the debug library. Originally designed for debugging the debug library itself.
#
# ## NOTES
#
#   ${FUNCNAME}    an array containing the function names for the calling stack. When called without an index, returns the current function name
#                  note: this is 'source' if the script is sourced and the line of code is outside of a function)
#   ${BASH_SOURCE} an array containing the script names for the calling stack. When called without an index, returns the file name of the script containing the current line of code.
#   $LINENO        a bash builtin variable containing the line number of the current line of code.
#   ${BASH_LINENO} an array containing line numbers for the calling stack. When called without an index, returns the line number of the immediate **parent** code.
#
##

# colours. We prefix these with db to avoid overwriting parent variables
db_blue="\e[0;94m"
db_bcyan="\e[1;36m"
db_yellow="\e[0;33m"
db_purple="\e[0;35m"
db_green="\e[0;92m"
db_red="\e[0;91m"
db_resetcolour="\e[0m"

#######################################
# Helper functions                    #
#######################################
# echoerr
#   echoes on stderr ( &2). we want to echo most 'info' style messages to stderr, because
#   when checking output in tests, we want the test to only read output that was designed to be read in a script
#   i.e. 'stdout'
echoerr () {
    db_blue="\e[0;94m"
    db_resetcolour="\e[0m"
    1>&2 echo -e "${db_blue}$*${db_resetcolour}"
}
[[ "${ENV_DEBUGLEVEL^^}" =~ "DEBUG" && ! "$ENV_DEBUGLEVEL" < "debug5" ]] && echoerr "debug5: Entering ${BASH_SOURCE[0]}:$LINENO"
# CallFunction.
#   Calls a function, echoing its name before doing so, when debug mode is on.
#   Written before BashDebug was updated to print the calling function name.
CallFunction () {
    [[ "${ENV_DEBUGLEVEL^^}" =~ "DEBUG" && ! $ENV_DEBUGLEVEL < "debug5" ]] && echoerr "debug5: Entering ${FUNCNAME[0]}. Called by ${FUNCNAME[1]} from ${BASH_SOURCE[1]}:${BASH_LINENO[0]} with offset_adjustment of: ${offset_adjustment:-none}" # < debugging the debug library
    [[ ${ENV_DEBUGLEVEL^^} =~ "DEBUG" && ! $ENV_DEBUGLEVEL < "debug1" ]] && echoerr "Calling function $1"
    eval "$*"
    exit
}
# GetCode
#   Gets a line of code $2 from a file $1.
GetCode () {
    [[ "${ENV_DEBUGLEVEL^^}" =~ "DEBUG" && ! $ENV_DEBUGLEVEL < "debug7" ]] && echoerr "debug7: Entering ${FUNCNAME[0]}. Called by ${FUNCNAME[1]} from ${BASH_SOURCE[1]}:${BASH_LINENO[0]} with offset_adjustment of: ${offset_adjustment:-none}" # < debugging the debug library
    [[ ! $ENV_DEBUGLEVEL < "debug7" ]] && echoerr "debug4: ${FUNCNAME[0]}: \$1 is $1, \$2 is $2"
    scriptfullpath=${1:?${FUNCNAME[0]} needs scriptfullpath on \$1!}
    line=${2:?${FUNCNAME[0]} needs line number on \$2!}
    cat -n "$scriptfullpath" | grep -w -P "^\s{3,}$line"
}

##
# DESCRIPTION:
#   Padding
# INPUTS:
#  $1 [optional] the number of characters to pad. Defaults to 4
##
# shellcheck disable=SC2120 # disable warning about not passing arguments because the args $1 and $2 are optional in this function.
function Padding {
    padlength=${1:-4}
    padding=$(printf "%+$padlength"s)
    echo "$padding"
}

function PrintBashSource {
    for (( i=0; i < $(( ${#BASH_SOURCE[@]} -1 )); i++ )); do
        echoerr "$i ${BASH_SOURCE[$i]}"
    done
}


#######################################
# Core debug functions                #
#######################################

##
# DESCRIPTION
#   PrintTable. Prints a table of the bash builtin arrays FUNCNAME, BASH_SOURCE and BASH_LINENO
# USAGE
#
# NOTES
##
function PrintTable {

    # exit the function if not in debug mode
    [[ ! "${ENV_DEBUGLEVEL^^}" =~ "DEBUG" ]] && return 0

    # debug debugging
    [[ "${ENV_DEBUGLEVEL^^}" =~ "DEBUG" && ! $ENV_DEBUGLEVEL < "debug5" ]] && echoerr "debug5: Entering ${FUNCNAME[0]}. Called by ${FUNCNAME[1]} from ${BASH_SOURCE[1]}:${BASH_LINENO[0]} with offset_adjustment of: ${offset_adjustment:-none}" # < debugging the debug library

    # optional offset
    local offset
    offset=$(( offset_adjustment + 1 ))
    [[ ! $ENV_DEBUGLEVEL < "debug5" ]] && [[ $OFFSET ]] && echoerr "debug5: ${FUNCNAME[0]}: I was given OFFSET=$OFFSET"
    [[ $OFFSET ]] && offset=$OFFSET #offset=${OFFSET:-$offset} # OFFSET, if present, overrides any defaults
    [[ ! $ENV_DEBUGLEVEL < "debug6" ]] && echoerr "debug6: ${FUNCNAME[0]}: resulting 'offset' after calculations: $offset"

    # get the line of code so we can tell where we are in case that matters
    line=${BASH_LINENO[$(( i -1 ))]}
    line_parent=${BASH_LINENO[-2]}
    [[ ! $ENV_DEBUGLEVEL < "debug5" ]] && echoerr "debug4: we're currently on line:$LINENO. Parent line: $line_parent. Code:"

    # print table
    echoerr "+-------------------------------------------------------------------------------------+"
    echoerr "|       \${FUNCNAME[@]}     |           \${BASH_SOURCE[@]}          | \${BASH_LINENO[@]} |"
    echoerr "+-------------------------------------------------------------------------------------+"
    local i=0 # ignore offsets. This is for troubleshooting the printtable function itself
    local i_line=$i

    echoerr "| [$i] $(printf "%-20s" "${FUNCNAME[$i]}") | [$i] $(printf "%-32s" "${BASH_SOURCE[$i]}") | [$i] $(printf "%-13s" "${BASH_LINENO[$i]}") |"
    while [[ $i -lt $(( ${#FUNCNAME[@]} -1 )) ]]; do
        (( i++ ))
        (( i_line++ ))
        echoerr "| [$i] $(printf "%-20s" "${FUNCNAME[$i]}") | [$i] $(printf "%-32s" "${BASH_SOURCE[$i]}") | [$i] $(printf "%-13s" "${BASH_LINENO[$i]}") |"
    done

    echoerr "+-------------------------------------------------------------------------------------+"

    # offset linenumbers for comparison
    echoerr "Experimental - WIP:"
    echoerr "+-------------------------------------------------------------------------------------+"
    echoerr "|     $(printf "%-20s" "FUNCTION") |             $(printf "%-22s" "CALLED BY")   |     $(printf "%-13s" "LINE") |"
    echoerr "+-------------------------------------------------------------------------------------+"
    local i=$((0+offset))
    local i_line=$(( i - 1 ))

    echoerr "| [$i] $(printf "%-20s" "${FUNCNAME[$i]}") | [$i] $(printf "%-32s" "${BASH_SOURCE[$i]}:${BASH_LINENO[1]}") | [-] $(printf "%-13s" "${BASH_LINENO[1]}") |"
    while [[ $i -lt $(( ${#FUNCNAME[@]} -1 )) ]]; do
        (( i++ ))
        (( i_line++ ))
        echoerr "| [$i] $(printf "%-20s" "${FUNCNAME[$i]}") | [$i] $(printf "%-32s" "${BASH_SOURCE[$i]}:${BASH_LINENO[$i_line]}") | [$i] $(printf "%-13s" "${BASH_LINENO[$i_line]}") |"
    done

    echoerr "+-------------------------------------------------------------------------------------+"

    # print lines of code
    if [[ ! $ENV_DEBUGLEVEL < "debug6" ]]; then
        local i=$((0+offset))
        local i_line=$(( i + 1 ))

        # script_parent=$(( 3 )) # PrintTable is always called by DetailedStackTrace which is always called by BashDebug
        # scriptfullpath=${BASH_SOURCE[$parent]}

        while [[ $i -lt $(( ${#FUNCNAME[@]} -1 )) ]]; do
            scriptpath=${BASH_SOURCE[$i]}
            line=${BASH_LINENO[$i_line]}
            # line_i_line=${BASH_LINENO[$i_line]}
            # echoerr "debug6:      i[$i]: ${BASH_SOURCE[$i]}:${BASH_LINENO[$i]}: $(GetCode $scriptpath $line)"
            echoerr "debug6: i_line[$i_line]: ${BASH_SOURCE[$i]}:${BASH_LINENO[$i_line]}: $(GetCode "$scriptpath" $line)"
            (( i++ ))
            (( i_line++ ))
        done
    fi


    [[ ! $ENV_DEBUGLEVEL < "debug4" ]] && echoerr "debug4: Leaving ${FUNCNAME[0]}."
}

##
# Prints a simple stack trace
##
function SimpleStackTrace {

    # exit if loglevel isn't debug
    [[ ! "${ENV_DEBUGLEVEL^^}" =~ "DEBUG" ]] && return 0

    # '! x < y' - 'is x not less than y' is a trick to do "greater than or equal to" on strings. A longer option is [[ "x" > "y" || "x" == "y"]]
    [[ "${ENV_DEBUGLEVEL^^}" =~ "DEBUG" && ! $ENV_DEBUGLEVEL < "debug5" ]] && echoerr "debug5: Entering ${FUNCNAME[0]}. Called by ${FUNCNAME[1]} from ${BASH_SOURCE[1]}:${BASH_LINENO[0]} with offset_adjustment of: ${offset_adjustment:-none}" # < debugging the debug library

    # calculate offset for this function
    local offset=$offset_adjustment
    [[ "${ENV_DEBUGLEVEL^^}" =~ "DEBUG" && ! $ENV_DEBUGLEVEL < "debug4" ]] && [[ $OFFSET ]] && echoerr "debug4: ${FUNCNAME[0]}: I was given OFFSET=$OFFSET"
    [[ $OFFSET ]] && offset=$OFFSET # OFFSET, if present, overrides any defaults
    [[ "${ENV_DEBUGLEVEL^^}" =~ "DEBUG" && ! $ENV_DEBUGLEVEL < "debug6" ]] && echoerr "debug6: ${FUNCNAME[0]}: resulting 'offset' after calculations: $offset" # should be -vvv

    db_blue="\e[0;94m"
    db_resetcolour="\e[0m"
    if [[ -t 1 ]]; then
        # only do this if we're running in a terminal because it breaks jq output by adding ansi colour codes
        # another fix could be adding the echo -e ${db_blue} onto every echo line in the function
        echo -ne "${db_blue}"
    fi

    # calculate the depth of the stack. Note that due to the nature of while loops, frame will
    # end up as one greater than the length of the array.
    # so we subtract one before using further on in the function.
    local frame=0;
    while caller $frame > /dev/null; do
        ((frame++))
    done
    ((frame--))

    for ((i=frame; i>=$(( 0 + offset )); i--)); do
        # the && is so we don't print the corner brace on the last iteration
        # echoerr doesn't support -n yet so we use 1>&2 echo
        caller "$i" 1>&2 && 1>&2 echo -n "$(Padding $(((i-frame) * 4)) )└─"
    done
    echoerr "done"

    if [[ -t 1 ]]; then
        # only do this if we're running in a terminal because it breaks jq output by adding ansi colour codes
        # another fix could be adding the echo -e ${db_blue} onto every echo line in the function
        echo -ne "${db_resetcolour}"
    fi

    [[ "${ENV_DEBUGLEVEL^^}" =~ "DEBUG" && ! $ENV_DEBUGLEVEL < "debug4" ]] && echoerr "debug4: Leaving ${FUNCNAME[0]}"

}
#SimpleStackTrace

###
# This function prints out the calling tree Bottom Down
# Todo: make a Top Down function (like main > parent script > child1 > child 2)
##grep notes
#     -w - match whole word only (otherwise grep 17 matches 170, 172 etc.)
#     -P - use Perl regex.
#      ^ - match beginning of line
#     \s - whitespace
#   {3,} - 3 or more of the preceding token (ie. \s)
##Other Notes
#  (( i++ )) is bash syntax to increment loop counter
###
function DetailedStackTrace {

    [[ "${ENV_DEBUGLEVEL^^}" =~ "DEBUG" && ! $ENV_DEBUGLEVEL < "debug5" ]] && echoerr "debug5: Entering ${FUNCNAME[0]}. Called by ${FUNCNAME[1]} from ${BASH_SOURCE[1]}:${BASH_LINENO[0]} with offset_adjustment of: ${offset_adjustment:-none}" # < debugging the debug library

    # exit the function if not in debug mode
    [[ ! "${ENV_DEBUGLEVEL^^}" =~ "DEBUG" ]] && return 0

    # calculate offset. $OFFSET overrides other calculations and defaults, if present
    local offset
    offset=$(( 1 + offset_adjustment ))
    [[ $OFFSET ]] && offset=${OFFSET}
    [[ ! $ENV_DEBUGLEVEL < "debug6" ]] && echoerr "debug6: ${FUNCNAME[0]}: resulting 'offset' after calculations: $offset"

    # print the function tree
    local i=$(( offset ))
    [[ ${FUNCNAME[$i]} ]] && echoerr "debug1: I am ${FUNCNAME[$i]} at ${BASH_SOURCE[$i]}:$((${BASH_LINENO[$offset_adjustment]}-1))"
    while [[ $i -lt $(( ${#FUNCNAME[@]} -1 )) ]]; do
        (( i++ ))
        parent=$((i+1))
        scriptname="${BASH_SOURCE[$parent]}" # print full path so we can click hyperlinks in vscode :)
        scriptfullpath=${BASH_SOURCE[$parent]}
        line=${BASH_LINENO[$i]}

        # if 'parent scriptname' is empty, print the working directory path
        if ! [[ $scriptname ]]; then
            source="$(pwd)/${BASH_SOURCE[$i]}"
        else
            source="./${scriptname}:$line"
        fi

        # pretty-print
        char="└─"
        echoerr "$(Padding $(( (i-1) * 4 + 2)))${char}called by ${FUNCNAME[$i]} at ./${BASH_SOURCE[$i]}:${BASH_LINENO[$((i-1))]}"
        if [[ $line -gt 0 ]]; then
            char="├─"
            direction="on"
        else
            char="└─"
            direction="in"
        fi
        if [[ ${BASH_LINENO[$((i-1))]} -gt 0 ]]; then
            code=$(cat -n "${BASH_SOURCE[$i]}" | grep -w -P "^\s{3,}${BASH_LINENO[$((i-1))]}")
            [[ ${ENV_DEBUGLEVEL^^} =~ "DEBUG" && ! ${ENV_DEBUGLEVEL^^} < "DEBUG3" ]] && 1>&2 echoerr "$(Padding $(( i * 4 + 2)))│     └─Full line of code: [[[ ${db_bcyan}$code${db_blue} ]]]" # note: make this only print on -vvvv
        fi
        [[ ${FUNCNAME[$i]} ]] && echoerr "$(Padding $(( i * 4 + 2)))$char $direction $source"
    done
    # echoerr -e "\nPrint SimpleStackTrace to compare:"
    # SimpleStackTrace
    [[ ! $ENV_DEBUGLEVEL < "debug4" ]] && echoerr "debug4: Leaving ${FUNCNAME[0]}"

}

BashDebugLite () {

    # exit if loglevel isn't debug
    [[ ! "${ENV_DEBUGLEVEL^^}" =~ "DEBUG" ]] && { [[ $ENV_SPECIALDEBUG ]] && echoerr "special: ${FUNCNAME[0]}: logmode is not debug. Exiting."; return 0; }

    # standard debug header for all functions. Note an exception for BashDebugLite - we use the 'offset' variable from the parent function (BashDebug) scope, instead of 'offset_adjustment'.
    [[ "${ENV_DEBUGLEVEL^^}" =~ "DEBUG" && ! $ENV_DEBUGLEVEL < "debug5" ]] && echoerr "debug5: Entering ${FUNCNAME[0]}. Called by ${FUNCNAME[1]} from ${BASH_SOURCE[1]}:${BASH_LINENO[0]} with offset_adjustment of: ${offset_adjustment:-none} and args: ${*:-none}" # < debugging the debug library

    # calculate offset. uses offset from parent function BashDebug
    # minimum 2 (BashDebugLite+BashDebug)
    local offset=$(( offset + offset_adjustment )) # add the adjustment we've been given (usually logfunctions set this)
    offset_parent=$(( offset + 1 ))
    [[ "${ENV_DEBUGLEVEL^^}" =~ "DEBUG" && ! $ENV_DEBUGLEVEL < "debug6" ]] && echoerr "debug6: ${FUNCNAME[0]}: offset after calculations: $offset"

    # impersonate the calling function
    local me
    me=$([[ $ENV_DEBUGLEVEL == debug4 ]] && echo " ${FUNCNAME[0]}": )
    [[ "${ENV_DEBUGLEVEL^^}" =~ "DEBUG" && ! $ENV_DEBUGLEVEL < "debug" ]] && [[ ${FUNCNAME[$offset_parent]} ]] && echoerr "debug1:${me} Entering ${FUNCNAME[$offset]}. Called by ${FUNCNAME[$offset_parent]} from ./${BASH_SOURCE[$offset_parent]}:${BASH_LINENO[$offset]} with args: ${db_purple}${*:-none}${db_blue}" # < pretending to be the calling function.

    # leave function
    [[ "${ENV_DEBUGLEVEL^^}" =~ "DEBUG" && ! "$ENV_DEBUGLEVEL" < "debug5" ]] && echoerr "debug5: Leaving ${FUNCNAME[0]}"
}


#######################################
# Controller function                 #
#######################################
##
# DESCRIPTION
#   Main dispatcher function for people who want to put a single call in the top of all their functions,
#   and control the level using the ENV_DEBUGMODE variable.
#   The individual functions (DetailedStackTrace, SimpleStackTrace, PrintTable) can always still be called manually from anywhere.
# INPUTS
#   $@  - the arguments received by the calling function
#   ENV_DEBUGMODE - governs the format of the debug printouts
#   ENV_DEBUGLEVEL  - only matters when the LOGLEVEL is debug*, in which case we check which debug level ('debug' with no modifier is considered debug1)
# LEVELS
#   1 - default. normal debug loggins
#   2 - slightly more verbose
#   3
#   4,5,6: for debugging the debug library itself
##
function BashDebug {

    # exit if loglevel isn't debug
    [[ ! "${ENV_DEBUGLEVEL^^}" =~ "DEBUG" ]] && { [[ $ENV_SPECIALDEBUG ]] && echoerr "special: ${FUNCNAME[0]}: logmode is not debug. Returning 0."; return 0; }

    # standard debug header for all functions
    [[ "${ENV_DEBUGLEVEL^^}" =~ "DEBUG" && ! $ENV_DEBUGLEVEL < "debug5" ]] && echoerr "debug5: Entering ${FUNCNAME[0]}. Called by ${FUNCNAME[1]} from ${BASH_SOURCE[1]}:${BASH_LINENO[0]} with offset_adjustment of: ${offset_adjustment:-none} and args: ${*:-none}" # < debugging the debug library

    # offset
    local offset=$(( offset_adjustment + 1 ))

    ## ENV_DEBUGMODE:
    # ALL       will print everything 'PrintTable', 'SimpleStackTrace' and 'DetailedStackTrace' - very verbose
    # HIGH      prints both detailed function tree and simple stack trace
    # DETAIL    prints only detailed function tree
    # SIMPLE    prints only simple stack trace
    case ${ENV_DEBUGMODE^^} in

        "ALL")
            offset_adjustment=$offset BashDebugLite "$@"
            offset_adjustment=$offset SimpleStackTrace "$@"
            offset_adjustment=$offset DetailedStackTrace "$@"
            offset_adjustment=$offset PrintTable "$@"
            ;;

        "HIGH")
            offset_adjustment=$offset BashDebugLite "$@"
            offset_adjustment=$offset SimpleStackTrace "$@"
            offset_adjustment=$offset DetailedStackTrace "$@"
            ;;

        "DETAIL")
            [[ "${ENV_DEBUGLEVEL^^}" =~ "DEBUG" && ! $ENV_DEBUGLEVEL < "debug5" ]] && offset_adjustment=$offset BashDebugLite "$@"
            offset_adjustment=$offset DetailedStackTrace "$@"
            ;;

        "SIMPLE")
            offset_adjustment=$offset BashDebugLite "$@"
            offset_adjustment=$offset SimpleStackTrace "$@"
            ;;

        "LITE")
            offset_adjustment=$offset BashDebugLite "$@"
            ;;
        "")
            # do nothing if var is empty
            ;;
        *)
            # how do we get here??
            # warning if invalid DEBUGMODE or LOGLEVEL
            if [[ "$WARNING_PRINTED" == "false" ]]; then
                echoerr "${BASH_SOURCE[0]}": "${db_yellow}WARNING: unsupported value from environment variable ENV_DEBUGMODE: >> ${db_red}$ENV_DEBUGMODE${db_yellow} <<. Expected one of: ${db_green}[LITE|SIMPLE|DETAIL|HIGH|ALL]${db_resetcolour}"
                echoerr "${BASH_SOURCE[0]}": "${db_yellow}Proceeding with debug level 'DETAIL'${db_resetcolour}"
                WARNING_PRINTED="true"
            fi

            DetailedStackTrace
            ;;
    esac

    [[ "${ENV_DEBUGLEVEL^^}" =~ "DEBUG" && ! "$ENV_DEBUGLEVEL" < "debug5" ]] && echoerr "debug5: Leaving ${FUNCNAME[0]}"

    # return 0 if nothing else went wrong.
    # if we don't have this here then sourcing this script will fail because if loglevel
    # is not debug and/or loglevel is not debug5 or above, the conditional on the line
    # above fails (not usually an issue, but it is if it's the last line as the source
    # call will then return a non zero number.)
    return 0
}

# Call the main function ourselves, for testing this library directly from the terminal and to show that it's working when sourcing in another script
# manually set offset to 0 for the first printout. Subsequent printouts will the DEBUG_OFFSET value (unless overriden by user)
WARNING_PRINTED="false"
BashDebug "$@"
