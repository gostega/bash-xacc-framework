#!/bin/bash

##
# PadRight
#   Returns a string of padded with spaces to the right, to the total length specified.
# Inputs:
#  $1 the string to pad
#  $2 [optional] the number of characters to pad. Defaults to 40 if not provided.
# shellcheck disable=SC2120 # disable warning about not passing arguments. Because the args $1 and $2 are optional in this function.
#
# Usage:
#   PadRight "string" <total length>
# Example:
#   PadRight "mystring" 42
# or
#   echo "$(PadRight "my line of text" 20) optionalothertext"
# Result:
# $ echo "~ $(PadRight "test" 20) ~"
# ~ test                ~
##
PadRight() {
    [[ $(type -t "BashDebug") == function ]] && BashDebug "$*" # standard debug header for all functions
    string=$1
    total_length=${2:-40}
    # note: we echo on stdout because the output is used on the pipeline (by the calling function)
    echo -n "$string$(printf "%${total_length}s" {1..50})" | head -c $total_length # right padding. works only for spaces.
}

##
# Returns a sanitised date-time string suitable for filenames
# and other situations that don't like spaces or certain special
# characters.
##
GetSanitisedDatetime() {
    date +"%Y%m%dT%H%M%S"
}


##
# Function: DryRun
# Changes: (remove when updatedin proper changelog)
# 1.2.1 - fixed missing info in help text
# 1.3.0 - send info messages to stderr
#       - added DRYRUN_TESTMODE for only printing the command and nothing else.
# Source:   bash_common_functions
# Purpose:  to allow test (dry) running a script without taking action
# Version:  1.3.0
# Returns: (if no arguments)
#  0 - if ENV_DRYRUN is yes or true (case insensitive)
#  1 - otherwise
## Usage:
# ~~Simple Mode~~
#   Call the function before lines of code that do something impactful such as deleting or writing a file
#   DryRun || rm /etc/some/file
#       or
#   DryRun || bash ./test-that-takes-a-long-time-to-run.sh
#
# ~~Advanced Mode~~
#  Call the function but provide the line of code as an argument (enclose in quotes) e.g.
#   DryRun "echo "hi"" < this works. But more complicated commands may not - needs testing
#   DryRun "echo ""multi word echo statement""" < note additional escaping of quotes
#   DryRun "echo multi word echo statement" < this works
#  When working with nested quotation marks it's usually best to put the command in a separate variable first then quote it e.g.
#   DryRun "echo "hi there"" < this doesn't work - DryRun receives multiple arguments
#   command="echo "hi there"""
#   DryRun $command < this doesn't work. DryRun receives multiple arguments.
#   DryRun "$command" < this works
#    or
#   DryRun "rm /etc/somefile"
#    or
#   DryRun "echo "changed config" > /etc/somefile" # see Limitations
#
# Limitations:
#  - advanced mode doesn't work with < > redirectors without some modification See below notes on 'eval'
#  - advanced mode doesn't work with space escaping e.g. "rm my\ file" without some modification. See below notes on 'eval'
##
DryRun () {
    # standard debug header for all functions
    [[ $(type -t "BashDebug") == function ]] && BashDebug "$*"

    # sub-function to print example usage
    PrintExamples () {
        # shellcheck disable=SC2089
        1>&2 cat <<EOF
Example Usage:
    command="aws iam get-role --name=what --param=arg --output=./results/outfile.csv"
    DryRun "\$command"
    Example output (assuming ENV_DRYRUN=true):
    DRYRUN: would run this command: aws iam get-role --name=what --param=arg --output=./results/outfile.csv"
EOF
    }

    # if $1 is not present, just return 0 or 1 depending on ENV_DRYRUN value
    [[ $1 ]] || { [[ "${ENV_DRYRUN^^}" == "TRUE" ]] && return 0; return 22; }
    # if $2 is present, throw a warning
    [[ $2 ]] && 1>&2 echo "${FUNCNAME[0]}: Unexpected arg at \$2 ($2). Did you quote the entire command you're passing to DryRun? If not, it won't work" && PrintExamples && return 33
    # if $1 is present, run it as a command or echo it, depending on ENV_DRYRUN value
    if [[ "${ENV_DRYRUN^^}" == "TRUE" ]]; then
        if [[ "${DRYRUN_QUIET^^}" == "TRUE" ]]; then
          [[ $(type -t "LogVerbose") != function ]] && 1>&2 echo "$1"
          [[ $(type -t "LogVerbose") == function ]] && LogVerbose "$1"
        else
          [[ $(type -t "LogVerbose") != function ]] && 1>&2 echo "DRYRUN: would run this command: $1"
          [[ $(type -t "LogVerbose") == function ]] && LogVerbose "Would run this command: $1"
        fi
    else
        message="ENV_DRYRUN is '$ENV_DRYRUN' which != 'TRUE', therefore running command '$1'"
        if [[ "${DRYRUN_QUIET^^}" != "TRUE" ]]; then
          [[ $(type -t "LogVerbose") != function ]] && 1>&2 echo "$message"
          [[ $(type -t "LogVerbose") == function ]] && LogVerbose "$message"
        fi

        # note: Simply $1 works for most commands but not with > redirectors and "my\ file" space escaping (and possibly other things I haven't encountered yet)
        # If you need those, set DRYRUN_EVAL to true individually per command, once for the whole file, or invert the below if statement.
        # Consider reading up on eval risks.
        if [[ $DRYRUN_EVAL ]]; then
            eval "$1"
        else
            $1
        fi
    fi
}

CheckEC2Instance() {
  [[ $(type -t "BashDebug") == function ]] && BashDebug "$*" # standard debug header for all functions

  # check arguments
  local instance_id
  instance_id="${1:?Please provide the instance id of the desired EC2 instance \$1}" || return 7

  # do logic
  curl_command="curl -s --max-time 1 http://169.254.169.254/latest/meta-data/instance-id"
  LogVerb "Running '$curl_command'"
  if curl_result=$($curl_command); then
    if [[ "$curl_result" == "$instance_id" ]]; then
      return 0
    else
      LogVerb "We're on an instance ($curl_result), but we expected '$instance_id'. Or, curl returned something unexpected."
      return 1
    fi
  else
    curl_err=$?
    if [[ $curl_err -eq 28 ]]; then
      LogVerb "curl command timed out (ERR_CODE 28). Assuming we're not on the right instance."
    else
      LogVerb "Some error happened with the curl command (return code: $curl_err). Assuming we're not on the right instance."
    fi
    return $curl_err
  fi
  LogError "This line shouldn't ever be reached!"
  return 66
}