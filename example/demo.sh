#!/bin/bash
# shellcheck disable=SC1091 # disable warnings about not being able to follow dynamic paths when sourcing files

##
# Objective
#   Demonstrates the correct usage of the xacc-library.sh
#   Demonstrates that the xacc-library works.
#
# Assumptions
#   - xacc framework is already setup in AWS (using the bootstrap script).
#   - aws cli tool is installed
#   - xacc_library.sh file is present in the parent folder
#
# Actions
#   1. Imports list of child accounts.
#   2. Imports the xacc_library.sh of the specified version
#   2. Uses your provided 'cross account admin' credentials to assume the central
#      account role e.g. 'devops-central-cross-account-admin'.
#   3. Loops through each account.
#     a. Uses the central role to assume the child role
#     b. Runs your desired command in the account.
#
# Usage
#   1. Check and update the variables in this script (CENTRAL_ACCOUNT_ID, MANAGED_ACCOUNTS)
#   2. Get credentials for the central account and paste them into your terminal (from your SSO provider, an access key, or wherever you obtain them)
#   3. Run the script
#
##

# standard script header
set -o pipefail

# Set default log and debug modes for this script
export ENV_LOGLEVEL=${ENV_LOGLEVEL:-"info"}
# export ENV_DEBUGMODE=${ENV_DEBUGMODE:-"lite"}
# export ENV_DEBUGLEVEL=${ENV_DEBUGLEVEL:-"debug3"}

######################################################
# VALUES RELATING TO THE CROSS ACCOUNT FRAMEWORK
######################################################
# Note: this is a simple example and for easy reading
# we will just hard code these values at the top of the script.
# But normally, I'd recommend having them in a re-usable dotenv file
# and importing them. An example of importing is below.

##
# Hard code method
##
# The aws account id of the central account
export XACC_CENTRAL_ACCOUNT_ID="111111111111" # read by the library
# A list of all AWS accounts which we care about for this script.
declare -a MANAGED_ACCOUNTS
MANAGED_ACCOUNTS=(
    123456789123 # example account id (tests on this will fail)
    333333333333 # RnD account ID
)

##
# Optional import method (with hardcode fallbacks)
##
# xacc_values_filename="xacc-values.env"
# [[ -f "$xacc_values_filename" ]] && source "$xacc_values_filename"
# # The account ID of the central role
# XACC_CENTRAL_ACCOUNT_ID=${XACC_CENTRAL_ACCOUNT_ID:-"111111111111"}
# XACC_CENTRAL_ACCOUNT_AWS_PROFILE=${XACC_CENTRAL_ACCOUNT_AWS_PROFILE:-"Assuming that you're pasting credentials into the shell..."}
# # shellcheck disable=SC2206 # ignoring shellcheck warning about using read -a or mapfile, because this works fine and is simple
# MANAGED_ACCOUNTS=(${MANAGED_ACCOUNTS:-${CHILD_ACCOUNTS_DOTENV[*]}})


#####################################################
#                 I M P O R T S                     #
#####################################################
# Importing supporting libraries
# Note: in this demo,

# Used for sourcing other scripts. Doing it this way allows
# us to call this script from any folder, and the imports will
# still work. E.g. bash folder/myscript.sh and bash myscript.sh both work.
SCRIPT_PATH=$(dirname "${BASH_SOURCE[0]}")

# Import versions of things we want to use
import_filename="${SCRIPT_PATH}"/packagelock
# shellcheck source=./packagelock
source "$import_filename" || { echo "Failed to import $import_filename"; exit 1; }

# Import the xacc_library
import_filename="$SCRIPT_PATH/../xacc_library.sh"
# shellcheck source=../xacc_library.sh
source "$import_filename" || { echo "Failed to import $import_filename"; exit 1; }

#####################################################
#              F U N C T I O N S                    #
#####################################################

# Log substitutes
# Allows script to still work when the log library isn't available
if ! [[ $(type -t "LogInfo") == function ]]; then
  1>&2 echo "$0: Logging library hasn't been imported or can't be found. We'll use stub log functions instead."
  LogError () { 1>&2 echo "$0: ERROR: $*"; }
  LogWarn () { 1>&2 echo "$0: WARN: $*"; }
  LogInfo () { 1>&2 echo "$0: INFO: $*"; }
  LogVerb () { 1>&2 echo "$0: VERB: $*"; }
  LogVerbose () { 1>&2 echo "$0: VERB: $*"; }
  LogDebug () { 1>&2 echo "$0: DEBUG: $*"; }
  LogRaw () { 1>&2 echo "$*"; }
fi


##
# Example demonstrating the usage of the xacc-library
# manually using the lower level AssumeXACCAdmin and AssumeXACCChild roles.
#
# Use xacc library to do the following
# 1. Check auth - we want to be authed with the cross-account-admin central account (ControlTower)
# 2. Assume the XACC admin central role
# 3. For each account (excludes controltower for now)
# ~~loop start~~
# 3.a. assume the XACC child role for that account
# 3.b. list s3 bucket instances in the account
# ~~loop end~~
# shellcheck disable=SC2120
ManualMethod () {
  [[ $(type -t "BashDebug") == function ]] && BashDebug "$*" # standard debug header for all functions

  local batch_depth=${1:-0}
  LogDebug "batch_depth='$batch_depth' PARAM_BATCH_DEPTH='$PARAM_BATCH_DEPTH'"

  # assume the cross account admin central role once only at the start
  # all further assumptions ought to be done in subshells so we can return
  # to this one to do everything we need
  LogInfo "Assuming central cross account admin role..."
  if AssumeXACCAdmin; then
    LogInfo "Successfully assumed central cross account admin role."
    LogDebug "PARAM_NO_VERIFY='$PARAM_NO_VERIFY'"
    [[ $PARAM_NO_VERIFY ]] || LogVerb "$(2>&1 aws sts get-caller-identity)"

    ##
    # Do any initial work
    ##
    command="aws s3 ls"

    ##
    # Loop through child accounts
    ##
    LogInfo "Starting on child roles"
    [[ $PARAM_NO_VERIFY ]] || LogVerbose "Checking identity...$(2>&1 aws sts get-caller-identity)"
    # start the loop
    local i=0
    for child_account_id in "${MANAGED_ACCOUNTS[@]}"; do

      LogInfo "Processing child account #$i, '$child_account_id'"
      LogInfo "Command to run: $command"

      # Assume child role and run the command
      if return_message=$(AssumeXACCChild "$child_account_id" && command); then
        LogInfo "Successfully ran $command in account $child_account_id"
      else
        LogError "Failed to run $command in $child_account_id. Return code: '$?'. Details, if any: '$return_message'"
      fi

      (( ++i ))
      # exit loop if we've reached the required depth
      if [[ $batch_depth -gt 0 ]]; then
        if [[ $i -ge $batch_depth ]]; then
          LogVerbose "Have reached the loop limit ($batch_depth) passed to us on the commandline. Breaking from the loop"
          break
        fi
      fi
    done
  else
    err="$?"
    LogError "Failed to assume the cross account admin central role. Cannot proceed."
    return "$err"
  fi

}

##
# Example demonstrating the usage of the xacc-library
# using the higher level 'XACC' wrapper function to run commands.
#
# Note: there are two approaches.
# 1. Assume the XACC Admin role here, then call the XACC wrapper to run the command
# 2. Let the XACC Wrapper assume the admin role and then run the command
#
# Use xacc library to do the following
#   ~~loop start~~
#     1. Call the wrapper to run a command in the current child account
#   ~~loop end~~
# As we can see this is simpler than the lower level method.
##
# shellcheck disable=SC2120
WrapperMethod () {
  [[ $(type -t "BashDebug") == function ]] && BashDebug "$*" # standard debug header for all functions

  LogDebug "PARAM_BATCH_DEPTH='$PARAM_BATCH_DEPTH'"

  ##
  # Do any initial work
  ##
  command="aws s3 ls"

  ##
  # Loop through child accounts
  ##
  local i=0 # needed for --limit support
  # start the loop
  LogInfo "Starting on child roles"
  for child_account_id in "${MANAGED_ACCOUNTS[@]}"; do

    LogInfo "Processing child account #$i, '$child_account_id'"
    LogInfo "Command to run: $command"

    # Assume child role and run the command
    if result=$(XACC --target "$child_account_id" --command "$command"); then
      LogInfo "Successfully ran $command in account $child_account_id"
      # Here, you could redirect this to a text file name as with the account ID and the command (sanitised)
      # For this demo, we'll just print it on the console.
      LogInfo "Output: \n$result"
    else
      LogError "Failed to run $command in $child_account_id. Return code: '$?'. stdout, if any: '$return_message'"
    fi

    # The below stuff is just support for --limit
    (( ++i ))
    # exit loop if we've reached the required depth
    if [[ $PARAM_BATCH_DEPTH -gt 0 ]]; then
      if [[ $i -ge $PARAM_BATCH_DEPTH ]]; then
        LogVerbose "Have reached the loop limit ($PARAM_BATCH_DEPTH) passed to us on the commandline. Breaking from the loop"
        break
      fi
    fi
  done

}



# Usage info, used by -h|--help in the PARSE CLI ARGS section below
__usage="

  Note: all parameters are optional. The script will do nothing except print the usage info
        if no params are provided.

  META OPTIONS

    [--version]
      Print the version of the program. This is defined at the top of the file if compiled

    [-h|--help]
      Print this usage information.

  ACTION OPTIONS

    [--manual]
      Execute the manually coded example.

    [--wrapper]
      Execute the example coded with the wrapper.

    [--test <accountid>]
      Test single account (assumes --go already completed.)
      Requires --target-child-account VALUE where VALUE is the account ID of the
      child account which you want to test.

    [--test-all]
      Test that all accounts are accessible with our master role.

  SUPPLEMENTARY OPTIONS

    [-v|--verbose]
      Supplementary flag. Set loglevel to verbose. Note: this only captures events after param
      processing. To capture everything, supply ENV_DEBUGLEVEL=verbose on the commandline or
      export ENV_DEBUGLEVEL=verbose

    [--target-child-account]
      Supplementary flag. Required by --test to identify the desired child account to test.

    [--dryrun|--preview]
      Run through the script as normal but print out aws commands instead of actually running them

    [--limit|--batch-depth|--loop-depth]
      Limit operations to the specified number of accounts
      This flag supplements the --go and --test-all flags

    [--debug [<debugmode] ]
      Supplementary flag. Set loglevel to verbose. If supplied with a positional argument, sets that as ENV_DEBUGMODE
      Example: bash ${BASH_SOURCE[0]} --go --debug lite
      Note: this only captures events after param
      processing. To capture everything, supply ENV_DEBUGLEVEL=debug on the commandline or
      export ENV_DEBUGLEVEL=debug
"

PrintUsageInfo() {
  [[ -z "$__usage" ]] && { [[ -f ./usage ]] && . ./usage; } # __usage will already be present if compiled, so only try to source if it is empty
  1>&2 echo "${__usage:-"No help text found! Create ./usage and populate with __usage=\"your text\""}"
}

# if we received no arguments, output the help text
if [[ $# -eq 0 ]]; then
  1>&2 echo "$0: Error: No arguments received. Printing usage information."
  PrintUsageInfo
fi

#############################################################
#   P A R S E   C O M M A N D L I N E   A R G U M E N T S   #
#############################################################
# Credit: Drew Stokes [https://drewstokes.com/bash-argument-parsing]
# 'shift' keyword: # https://tldp.org/LDP/Bash-Beginners-Guide/html/sect_09_07.html
# In this script (bootstrap-ec2-inventory), functions go above the
# parsing CLI args section This is for simplicity and to reduce script length,
# hopefully thereby improving readability and maintainability.
# One problem with this approach, and why I don't normally do it,
# is it requires careful ordering of the arguments in the case statement.
# Because ordering now matters, with primary flags needing to come after
# secondary flags, lest the primary flag calls its function before
# becoming aware of some complementary flags.
PARAMS=""
while (( "$#" )); do
  LogDebug "Param: $1"
  case "$1" in
    # meta flag
    --version)
        # print the version of the program. This is defined at the top of the file if compiled
        [[ -n $__version ]] && echo "$__version"
        exit 0
        ;;
    # meta flag
    -h|--help)
        # shellcheck disable=SC1091
        PrintUsageInfo
        exit 0
        ;;
    # action flag
    --manual)
        export PARAM_MANUAL="TRUE"
        shift
        ;;
    # action flag
    --wrapper)
        export PARAM_WRAPPER="TRUE"
        shift
        ;;
    # action flag
    --test)
        PARAM_TEST="TRUE"
        # optional account id; --target-child-account still works too
        if [ -n "$2" ] && [ "${2:0:1}" != "-" ]; then
          PARAM_CHILD_ACCOUNT_ID=$2
          shift 2
        else
          shift
        fi
        ;;
    # action flag
    --test-all)
        PARAM_TESTALL="TRUE"
        shift
        ;;
    # supporting flag
    --target-child-account)
        if [ -n "$2" ] && [ "${2:0:1}" != "-" ]; then
          PARAM_CHILD_ACCOUNT_ID=$2
          shift 2
        else
          1>&2 echo "Error: Argument 1 (child account id) for $1 is missing. See --help for more details."
          exit 1
        fi
        ;;
    # supporting flag
    --limit|--batch-depth|--loop-depth)
        if [ -n "$2" ] && [ "${2:0:1}" != "-" ]; then
          PARAM_BATCH_DEPTH=$2
          shift 2
        else
          1>&2 echo "Error: Argument 1 (child account id) for $1 is missing. See --help for more details."
          exit 1
        fi
        ;;
    --*=|-*) # unsupported flags
        1>&2 echo "Error: Unsupported flag $1. See --help for more details."
        exit 1
        ;;
    *) # preserve positional arguments
        PARAMS="$PARAMS $1"
        shift
        ;;
  esac
done
# set positional arguments in their proper place
eval set -- "$PARAMS"


#####################################################
#             S C R I P T   B O D Y                 #
#####################################################
# This is the main script body. It does the following
# 1. Checks PARAM values and calls relevant functions
# 2. Cleans up

# Initialise action flag to see if we did anything
ACTION_FLAG=0

# check for manual param
if [[ -n $PARAM_MANUAL ]]; then
  ACTION_FLAG=1
  ManualMethod "$PARAM_BATCH_DEPTH"

  ## optional: check auth before even calling the loop function.
  ## Pros: Fails faster if issue with auth
  ## Cons: Can somteims mask underlying issues.
  # if CheckAWSAuth 1>&2; then
    # ManualMethod "$PARAM_BATCH_DEPTH"
  # else
  #   LogError "AWS credentials missing or invalid (maybe expired). Expected current valid credentials for the XACC Central Account."
  #   exit 3
  # fi
fi

# check for wrapper param
if [[ -n $PARAM_WRAPPER ]]; then
  ACTION_FLAG=1
  WrapperMethod
fi

# check for test param. Note that PARAM_CHILD_ACCOUNT_ID is now provided by --target
if [[ -n $PARAM_TEST ]]; then
  ACTION_FLAG=1
  TestSetup "$PARAM_CHILD_ACCOUNT_ID"
fi

# check for TestAllEC2Inv
if [[ -n $PARAM_TESTALL ]]; then
  ACTION_FLAG=1
  TestAll "$PARAM_BATCH_DEPTH"
fi

# If we get to the end and ACTION_FLAG is still 0, means nothing happened.
# This is to catch situations where there were arguments but they didn't cause
# any action (such as --verbose)
# Advise the operator to try --help
if [[ "$ACTION_FLAG" == 0 ]]; then
  LogWarn "No action specified. Try running with --help to see how to use the script."
fi

LogVerbose "End of script."

# End of script
