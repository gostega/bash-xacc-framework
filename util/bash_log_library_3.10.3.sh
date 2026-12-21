#!/bin/bash

##
# Function:     Log
# Version:      see './version' file in this project. 3.10.3
# Changelog:    see CHANGELOG.md at https://github.com/gostega/bash-log-library
# Description:  Reasonably advanced bash logging library. Has several useful features such as
# Output looks like: ./scriptname.sh:linenumber | timestamp | LOGLEVEL | function: message
## SETUP:
# 1. source the log script (source ./bash_log_library_X.Y.Z.sh) - InitLog runs automatically since 3.5.0
# 2. (optional) paste the PREAMBLE BLOCK
## USAGE:
#   Log $passedloglevel $message
# OR
#   Log[Debug|Info|Verb|Warn|Error] $message
# e.g.
# > Log INFO "Starting the fire"
# > LogInfo "Starting the fire"
# $passedloglevel can be whatever you want, at the moment it is just printed, except for Debug logs which only print if ENV_DEBUG=true (and if you've defined LDEBUG)
# Using Log instead of the alias LogInfo etc is useful if wanting to define ones own loglevels. Otherwise it's quicker and easer just to use the aliases. LogInfo, LogVerb, etc.

##--PREAMBLE BLOCK--##
# script preamble
#ME=$(basename "$0")
#Log "$LINFO" "Starting $ME bootstrap script"
#Log "$LINFO" "Running as user: $(whoami)"

##
# Helper functions
##
## FunctionExists.
# Returns result of declare -F which is 0 if function exists and something else otherwise.
# maintained in bash_common_functions repo
FunctionExists() {
     declare -F "$1" > /dev/null
}

##
# Set constants
##
# configurable options with sensible defaults
STDERR=">&2"
DEFAULT_OUTLEVEL="$STDERR"
DEFAULT_LOGMODE=${DEFAULT_LOGMODE:-"full"}
LOCAL_SCRIPT_PATH=$(dirname "${BASH_SOURCE[0]}") # added LOCAL_ prefix to avoid overriding parent script variable of the same name
DEBUG_LIB_VERSION="${DEBUG_LIB_VERSION:-"3.2.1"}" # take value from commandline or parent script, default to 3.2.1 otherwise
REVEAL_SOURCE_SCRIPTS=${REVEAL_SOURCE_SCRIPTS:-"false"} # take value from commandline or parent script, default to false otherwise
ENV_LOGLEVEL=${ENV_LOGLEVEL:-"error"} # have to default to error to account for compiled situations when parent script might running in quiet mode.
ENV_COLOUR=${ENV_COLOUR:-"true"}
# probably don't touch this one unless you really know what you're doing. It's mostly just here to stop errors when running with 'set -u'
envloglevel=${envloglevel:-2}

# labels
LDEBUG="DBUG"
LVERBOSE="VERB"
LINFO="INFO"
LWARN="WARN"
LERROR="ERR!"

# note: colours could probably someday be imported from bash_common_functions/bash_colours.sh
yellow="\e[0;33m"
green="\e[0;92m"
red="\e[0;91m"
resetcolour="\e[0m"

# check if we're being sourced or if we're being called
if [[ "${BASH_SOURCE[0]}" != "${0}" ]]; then
    [[ "${ENV_LOGLEVEL^^}" =~ "DEBUG" ]] && 1>&2 echo "${BASH_SOURCE[0]}:$LINENO: $LVERBOSE: Detected that we are being sourced"
    SOURCED="true"
else
    #echo "${BASH_SOURCE[0]}: Detected that we are being called. This script will do nothing unless sourced."
    SOURCED="false"
fi



###
# Import debug library
debuglibpath="$LOCAL_SCRIPT_PATH"/bash_debug_library_${DEBUG_LIB_VERSION}.sh
[[ ${ENV_LOGLEVEL^^} =~ VERB|DEBUG ]] && 1>&2 echo "${BASH_SOURCE[0]}:$LINENO: $LVERBOSE: Checking for debug library at $debuglibpath..."
#shellcheck disable=SC1091,SC1090
if [[ -f $debuglibpath ]]; then
    [[ ${ENV_LOGLEVEL^^} =~ VERB|DEBUG ]] && 1>&2 echo "${BASH_SOURCE[0]}:$LINENO: $LVERBOSE: Found $debuglibpath. Attempting to import..."
    if ! source "$debuglibpath"; then
        1>&2 echo "${BASH_SOURCE[0]}:$LINENO: debug library import failed! To halt on this error, set ENV_STRICT=true"
        [[ ${ENV_STRICT^^} =~ TRUE|ON ]] && exit 11
    fi
else
    [[ ${ENV_LOGLEVEL^^} =~ VERB|DEBUG ]] && 1>&2 echo "${BASH_SOURCE[0]}:$LINENO: $LVERBOSE: debug library file not found."
fi

##
# DESCRIPTION
#   Initialise the logging library.
# USAGE
#   InitLog
##
# shellcheck disable=SC2120 # As the log library gets sourced, InitLog can be called from anywhere, not just the current script. Shellcheck doesn't know this.
function InitLog {
    FunctionExists "BashDebug" && BashDebug "$@"

    # set ENV_DEBUG to true if ENV_LOGLEVEL=debug
    # shellcheck disable=SC2235
    ( [[ "${ENV_LOGLEVEL^^}" == "DEBUG" ]] && [[ -n $ENV_DEBUG ]] ) && ENV_DEBUG="true"

    # print initialisation message only if we are being sourced. prevents unwanted init messages e.g. in compiled scripts when printing usage info (--help)
    [[ "${ENV_LOGLEVEL^^}" =~ INFO|WARN|ERROR ]] || { [[ "$SOURCED" == "true" ]] && 1>&2 echo "${BASH_SOURCE[0]}:$LINENO: $LVERBOSE: initialising bash log library..."; }

    # convert the environmental loglevel to a number
    # syntax notes:
    # ${var,,}   - convert the variable to lowercase
    # debug[0-9] - debug with any digit 0-9 e.g. debug2, debug0, debug 7
    case ${ENV_LOGLEVEL,,} in

        "debug")
            1>&2 echo "${BASH_SOURCE[0]}:$LINENO: $LVERBOSE: logging with loglevel '$ENV_LOGLEVEL'."
            envloglevel=0
            export ENV_DEBUGMODE=${ENV_DEBUGMODE:-"DETAIL"}
            export ENV_DEBUGLEVEL=${ENV_DEBUGLEVEL:-"debug1"}
            ;;

        "verbose")
            # print initialisation message only if we are being sourced. prevents unwanted init messages e.g. in compiled scripts when printing usage info (--help)
            [[ "$SOURCED" == "true" ]] && 1>&2 echo "${BASH_SOURCE[0]}:$LINENO: $LVERBOSE: logging with loglevel '$ENV_LOGLEVEL'. Options: ENV_LOGLEVEL=[DEBUG|VERBOSE|INFO|WARN|ERROR]." # print initialisation message only if we are being sourced
            envloglevel=1
            ;;

        "info")
            envloglevel=2
            ;;

        "warn")
            envloglevel=3
            ;;

        "error")
            envloglevel=4
            ;;

        *)
            1>&2 echo "${BASH_SOURCE[0]}:$LINENO: WARNING: unsuported value from environment variable ENV_LOGLEVEL: >> $ENV_LOGLEVEL <<. Expected one of: debug, verbose, info, warn, error"
            1>&2 echo "${BASH_SOURCE[0]}:$LINENO: logging will proceed with loglevel 'info'"
            envloglevel=2
            ;;
    esac
}

# Inputs
#  $1 - the loglevel of the message
#  $2 - the message
#  $3 - alternate script name (e.g. Log $LINFO "Message here" ${BASH_SOURCE[0]})
# Note: # ${#array[@]} is bash only syntax for getting the number of elements in an array
function Log {

    # call the debug library (will only print out if ENV_DEBUGLEVEL is set appropriately - ie. at debug5 or above)
    # set local offset to 1 to offset this function in the debug printout, then add any adjustments we were given.
    local offset
    offset=$(( 1 + offset_adjustment ))
    [[ ${ENV_LOGLEVEL^^} =~ "DEBUG" && ! ${ENV_LOGLEVEL} < "debug5" ]] && FunctionExists "BashDebug" && offset_adjustment=$offset # we call BashDebug with the offset we currently running at. BashDebug has its own offset, which it'll add to this.

    local delimiter scriptname passedloglevel logmessage outlevel line
    delimiter=" | "

    # <experimental>
    if [[ ${REVEAL_SOURCE_SCRIPTS^^} =~ TRUE|YES|ON ]]; then
        sourcedepth=$(( ${#BASH_SOURCE[@]} - 2 ))  # get no. elements in the array and subtract 2
        [[ (( $sourcedepth -gt ${#BASH_SOURCE[@]} )) ]] && sourcedepth=${#BASH_SOURCE[@]}
        scriptname=${3:-$(basename "${BASH_SOURCE[$sourcedepth]}")}
    # </experimental>
    else
        scriptname=$0
    fi

    # returns red code if $1 is $LERROR and yellow code if $LWARN
    # returns reset code if $1 is either of the two
    GetLogColour() {
        colour=""
        if [[ ${ENV_COLOUR^^} == "TRUE" ]]; then
            # colours are turned on
            [[ "$1" == "$LWARN" ]] && colour=${yellow} && logresetcolour=$resetcolour
            [[ "$1" == "$LERROR" ]] && colour=${red} && logresetcolour=$resetcolour
        fi
        echo "$colour $logresetcolour"
    }

    # prep preamble components
    line=${BASH_LINENO[1]}
    calling_function=$([[ ${LOG_FUNCTIONS^^} == "TRUE" ]] && echo "${FUNCNAME[2]}: ")
    loglevel=$1
    # shellcheck disable=SC2207 # I don't want to use read -a because it requires writing to a temp file (<<<)
    colours=($(GetLogColour "$loglevel"))
    logcolour="${colours[0]}"
    logresetcolour="${colours[1]}"
    logmessage=$2
    timestamp="$([[ ! ${ENV_LOGTIMESTAMPS^^} =~ FALSE|NO ]] && echo "$(date +'%Y-%m-%d_%H:%M:%S')$delimiter")"
    ENV_LOGMODE=${ENV_LOGMODE:-$DEFAULT_LOGMODE}

    # print initialisation message once only, and only if we are being sourced
    PrintLogModeInit () {
        [[ ! "$INIT_PRINTED" == "true" ]] \
        && [[ "$SOURCED" == "true" ]] \
        && [[ ${ENV_LOGLEVEL^^} =~ VERB|DEBUG ]] \
        && 1>&2 echo "${BASH_SOURCE[0]}:$LINENO: $LVERBOSE: logging with logmode '$ENV_LOGMODE'. Options: [FULL(*default)|MODERATE|MINIMAL|RAW]." \
        && INIT_PRINTED="true"
    }

    # construct preamble
    case ${ENV_LOGMODE,,} in

        "full")
            PrintLogModeInit
            preamble="./$scriptname:$line$delimiter$timestamp$logcolour$loglevel$logresetcolour$delimiter${FUNCNAME[2]}: "
        ;;
        "moderate")
            PrintLogModeInit
            preamble="./$scriptname:$line$delimiter$timestamp$logcolour$loglevel$logresetcolour$delimiter$calling_function"
        ;;
        "minimal")
            PrintLogModeInit
            preamble="./$scriptname:$line$delimiter$calling_function"
        ;;
        "raw")
            PrintLogModeInit
            preamble=""
        ;;
        *)
            if [[ "$WARNING_PRINTED" == "false" ]]; then
                1>&2 echo -e "${BASH_SOURCE[0]}": "${yellow}WARNING: unsupported value from environment variable 'ENV_LOGMODE': >> ${red}$ENV_LOGMODE${yellow} <<. Expected one of: ${green}[FULL(*default)|MODERATE|MINIMAL|RAW]${resetcolour}"
                1>&2 echo -e "${BASH_SOURCE[0]}": "${yellow}Proceeding with mode '$DEFAULT_LOGMODE'. (Note: this is the default if nothing is specified).${resetcolour}"
                WARNING_PRINTED="true"
            fi
        ;;
    esac

    # convert the passed loglevel to a number
    case $1 in

        "$LDEBUG")
            scriptname="$scriptname "depth:[$sourcedepth]""
            passedloglevel=0
            outlevel=$DEFAULT_OUTLEVEL
            ;;

        "$LVERBOSE")
            passedloglevel=1
            outlevel=$DEFAULT_OUTLEVEL
            ;;

        "$LINFO")
            passedloglevel=2
            outlevel=$DEFAULT_OUTLEVEL
            ;;

        "$LWARN")
            passedloglevel=3
            outlevel=$DEFAULT_OUTLEVEL
            ;;

        "$LERROR")
            passedloglevel=4
            outlevel=$DEFAULT_OUTLEVEL
            ;;

        *)
            1>&2 echo "${BASH_SOURCE[0]}:$LINENO: ${FUNCNAME[0]}: ERROR: invalid loglevel. Expected one of: $LDEBUG $LVERBOSE $LINFO $LWARN $LERROR"
            ;;
    esac

    # print message if passed log is within bounds of defined environment loglevel
    if [ $passedloglevel -ge $envloglevel ]; then
        echocommand="echo -e \"$preamble$logmessage\" $outlevel"
        eval "$echocommand"
    fi
}

## set aliases
# this syntax (SomeName () { ; } is just a shorter way of defining functions
# $@ means "all arguments" so basically just forwarding everything to the Log function and adding the loglevel.
# we have to use this instead of alias LogInfo="Log \$LINFO" because of bash script limitations
LogInfo () { offset_adjustment=1 Log $LINFO "$@"; }
LogVerb () { offset_adjustment=1 Log $LVERBOSE "$@"; }
LogVerbose () { offset_adjustment=1 Log $LVERBOSE "$@"; }
LogWarn () { offset_adjustment=1 Log $LWARN "$@"; }
LogError () { offset_adjustment=1 Log $LERROR "$@"; }
LogDebug () { offset_adjustment=1 Log $LDEBUG "$@"; }

# get LOGLEVEL from environment, default to 'info' if not present
ENV_LOGLEVEL=${ENV_LOGLEVEL:-"info"}

# test logging
TestOutput () {
    [[ ${ENV_LOGLEVEL^^} =~ "DEBUG"$ ]] && envloglevel=0
    Log "$LDEBUG" "Test log - this line should only be visible when loglevel is DEBUG"
    LogDebug "Test alias function LogDebug. Same as above."
    if [[ ${ENV_LOGLEVEL^^} =~ "DEBUG" ]] || [[ $envloglevel == 0 ]]; then
        envloglevel=0
        LogVerb "This is a verbose log"
        LogInfo "This is an info log"
        LogWarn "This is a warning. Something failed, but it won't stop the operation of the script, probably."
        LogError "This is an error. Something went wrong and we cannot or ought not continue."
    fi
}

InitLog
WARNING_PRINTED="false"