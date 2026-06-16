#!/bin/bash

##
# PURPOSE
#   Provide a library of functions to assist in performation actions across
#   multiple AWS accounts, using bash.
# USAGE
#   1. Source this file into your script or even into a terminal.
#   2. Set the required variables in your environment beforehand.
#     - usually by defining them in a .env file and sourcing that, or
#     - defining them at the top of your script.
#   3. Use the functions in your script (such as XACC, AssumeXACCAdmin, AssumeXACCChild)
##

###########################################################################
# CONSTANTS
#--------------------------------------------------------------------------
XACC_CENTRAL_ROLE_NAME="${XACC_CENTRAL_ROLE_NAME:-"devops-cross-account-admin-central-role"}"
XACC_CENTRAL_ROLE_ARN="${XACC_CENTRAL_ROLE_ARN:-"arn:aws:iam::${XACC_CENTRAL_ACCOUNT_ID:?not set}:role/${XACC_CENTRAL_ROLE_NAME:?not set}"}"
XACC_CHILD_ROLE_NAME="${XACC_CHILD_ROLE_NAME:-"devops-cross-account-admin-child-role"}"


###########################################################################
# FUNCTIONS
#--------------------------------------------------------------------------

# Log substitutes
# To let us use Log functions in code while also handling situations where this script file
# may be used in isolation without access to the logging library
if ! [[ $(type -t "LogInfo") == function ]]; then
  LogInfo () { 1>&2 echo "$0: $*"; }
  LogVerb () { 1>&2 echo "$0: $*"; }
  LogVerbose () { 1>&2 echo "$0: $*"; }
  LogWarn () { 1>&2 echo "$0: $*"; }
  LogError () { 1>&2 echo "$0: $*"; }
  LogDebug () { 1>&2 echo "$0: $*"; }
  LogRaw () { 1>&2 echo "$*"; }
fi

##
# PURPOSE
#   This function contains logic to assume an aws role
# INPUTS
#   arn         the arn of the role to be assumed
#   [profile]   profile name (must reside in ~/.aws/credentials) optional, only required when there is no default profile defined.
#   [session]   an arbitrary label to identify the session
# OUTPUTS
#   fixme
##
AssumeRole () {
  [[ $(type -t "BashDebug") == function ]] && BashDebug "$*" # standard debug header for all functions

  local __usage
  __usage="

    -r|--role-arn 'arn'
        The arn of the role you wish to assume.

    [-n|--no-verify]
        Indicate you do not wish to verify role assumption by checking 'aws sts get-caller-identity'
        Usually used in bulk scenarios where the extra second time saved is important.

    [-p|--profile 'profile']
        Optional profile to use to assume the role (must exist in ~/.aws/credentials). If not
        already authenticated (e.g. on an EC2 instance with role assigned or in a terminal session
        with credentials in environment variables) and no profile is provided, AssumeRole will fail.

    [-s|--session-name 'string']
        Optional string to use to use as a label for the session (DEFAULT: mysession-\$profile-$(GetSanitisedDatetime))

    [-t|--target-account 'accountid']
        [PLANNED] Optional target account in which the role resides. Mostly a sanity check

    [-c|--command-to-run 'command to run']
        [PLANNED] Optional command to run after assuming target role.

  "
  #############################################################
  #   P A R S E   C O M M A N D L I N E   A R G U M E N T S   #
  #############################################################
  # Credit: Drew Stokes [https://drewstokes.com/bash-argument-parsing]
  # 'shift' keyword: # https://tldp.org/LDP/Bash-Beginners-Guide/html/sect_09_07.html
  PARAMS=""
  while (( "$#" )); do
    case "$1" in
      -h|--help)
          # shellcheck disable=SC1091
          [[ -z "$__usage" ]] && { [[ -f ./usage ]] && . ./usage; } # __usage will already be present if compiled, so only try to source if it is empty
          1>&2 echo "${__usage:-"No help text found! Create ./usage and populate with __usage=\"your text\""}"
          [[ -z ${BASH_SOURCE[*]} ]] && exit 0 # only exit if we're inside a script, not if we're sourced (otherwise it kills our terminal)
          return 0
          ;;
      -n|--no-verify)
          local PARAM_NO_VERIFY="TRUE"
          shift
          ;;
      -r|--role-arn)
          if [ -n "$2" ] && [ "${2:0:1}" != "-" ]; then
            PARAM_ARN_TO_ASSUME=$2
            shift 2
          else
            1>&2 echo "Error: Argument for $1 is missing"
            [[ -z ${BASH_SOURCE[*]} ]] && exit 1 # only exit if we're inside a script, not if we're sourced (otherwise it kills our terminal)
            return 1
          fi
          ;;
      -p|--profile)
          if [ -n "$2" ] && [ "${2:0:1}" != "-" ]; then
            PARAM_PROFILE=$2
            shift 2
          else
            1>&2 echo "Error: Argument for $1 is missing"
            [[ -z ${BASH_SOURCE[*]} ]] && exit 1 # only exit if we're inside a script, not if we're sourced (otherwise it kills our terminal)
            return 1
          fi
          ;;
      -s|--session-name)
          if [ -n "$2" ] && [ "${2:0:1}" != "-" ]; then
            PARAM_SESSION_NAME=$2
            shift 2
          else
            1>&2 echo "Error: Argument for $1 is missing"
            [[ -z ${BASH_SOURCE[*]} ]] && exit 1 # only exit if we're inside a script, not if we're sourced (otherwise it kills our terminal)
            return 1
          fi
          ;;
      --*=|-*) # unsupported flags
          1>&2 echo "${FUNCNAME[0]}: Error: Unsupported flag $1"
          [[ -z ${BASH_SOURCE[*]} ]] && exit 1 # only exit if we're inside a script, not if we're sourced (otherwise it kills our terminal)
          return 1
          ;;
      *) # preserve positional arguments
          PARAMS="$PARAMS $1"
          shift
          ;;
    esac
  done
  # set positional arguments in their proper place
  eval set -- "$PARAMS"

  # get values from environment or CLI
  local desired_arn session profile
  desired_arn=${PARAM_ARN_TO_ASSUME:?Please provide the arn of the role you wish to assume. See $__usage}
  profile=${PARAM_PROFILE:-""} #:?Please provide the profile to use for assuming the role} # only necessary if not already authenticated (e.g. on an EC2 instance with role assigned, it is already authenticated)
  session=${PARAM_SESSION_NAME:-"mysession-$profile-$(GetSanitisedDatetime)"} # arbitrary label

  ##
  # Assume the role
  ##

  # Check if the role is already assumed
  local current_role
  current_role="$(aws sts get-caller-identity | jq .Arn -r)"
  if [[ "$desired_arn" != "${current_role}" ]]; then

    # construct command
    if [[ "$profile" != "" ]]; then
        profileflag="--profile $profile"
    fi
    command="aws sts assume-role --role-arn $desired_arn --role-session-name $session $profileflag"
    LogVerbose "Calling command '$command'"

    # call the command
    if json=$(eval $command); then
      err=$?

      # extract fields from json
      keyid=$(echo "$json" | jq -r .Credentials.AccessKeyId)
      key=$(echo "$json" | jq -r .Credentials.SecretAccessKey)
      token=$(echo "$json" | jq -r .Credentials.SessionToken)

      # echo keyid  $keyid >> temp.log # debugging
      # echo key    $key >> temp.log # debugging
      # echo token  $token >> temp.log # debugging

      # export
      export AWS_ACCESS_KEY_ID=$keyid
      export AWS_SECRET_ACCESS_KEY=$key
      export AWS_SESSION_TOKEN=$token

      # verify
      if [[ -z ${PARAM_NO_VERIFY^^} ]]; then # -z returns true when variable is empty or unset
        LogVerb "aws sts assume-role command succeeded, but just double checking using get-caller-identity:"
        1>&2 aws sts get-caller-identity || err=$?
      fi
    else
        err=$?
    fi
  else
    LogVerb "Already authenticated with the $desired_arn"
    return 0
  fi

  return $err
}

##
# Function: XACC
# Source:   aws-ec2-inventory
# Purpose:  A wrapper to streamline running aws commands in managed accounts via role assumption.
# Details:  Assumes the cross(X) ACCount (XACC) admin central role, then uses that to assume the cross accountchild role
#           If successful, then runs the provided --command in the assumed child account.
# Version:  0.1.0
# Dependencies:
#   - AssumeRole
# Inputs:
#   the account ID of the child account in which to run the command
#   the command to run. See __usage for more detail.
# Returns: (if no arguments)
#  0 - if the role assumption and command completed successfully
#  1 - otherwise
## Usage:
# ~~Manual Subshell Mode~~
#   result=$(XACC && 'aws ec2 describe-instances')
#     This is possible but the XACC wrapper was written to avoid the limitations that are inherent in this method.
#     Instead, use the Normal Method, below.
#
# ~~Normal Mode~~
#  Call the function with the desire line of code as an argument (enclosed in quotes) e.g.
#   XACC --child 3820973627 --command "aws ec2 describe-instances"
#   XACC "aws ec2 some-command ""multi word echo statement""" < note additional escaping of quotes
#   XACC "aws ec2 another-command param1 param2"
#
#  When working with nested quotation marks it's usually best to put the command in a separate variable first then quote it e.g.
#   XACC "echo "hi there"" < this doesn't work - XACC receives multiple arguments
#   quoted_string="my quoted string"
#   command="aws ec2 some-command $quoted_string"
#     then
#   XACC $command < this doesn't work. XACC receives multiple arguments.
#   XACC "$command" < this works
#    or
#   XACC "aws ec2 some-command "changed config" > /etc/somefile" # see Limitations
#
# Limitations:
#  - Normal mode doesn't work with < > redirectors without some modification See below notes on 'eval'
#  - Normal mode doesn't work with space escaping e.g. "aws s3 ls my\ bucketname" without some modification. See below notes on 'eval'
##
XACC () {
  # standard debug header for all functions
  [[ $(type -t "BashDebug") == function ]] && BashDebug "$*"


  local __usage
  __usage="

    -t|--target-account|--child-account 'id'
        The accound ID of the child account in you wish to run the command.

    -c|--command 'quoted command'
        The command you wish to run in the child managed account.

    [-n|--no-verify]
        Indicate you do not wish to verify role assumption by checking 'aws sts get-caller-identity'
        Usually used in bulk scenarios where the extra second time saved is important.

    [-p|--profile 'profile']
        Optional profile to use to assume the role (must exist in ~/.aws/credentials). If not
        already authenticated (e.g. on an EC2 instance with role assigned or in a terminal session
        with credentials in environment variables) and no profile is provided, AssumeRole will fail.

    [-s|--session-name 'string']
        Optional string to use to use as a label for the session (DEFAULT: mysession-\$profile-$(GetSanitisedDatetime))

  "

  # sub-function to print example usage
  PrintUsage () {
    # shellcheck disable=SC2089
    1>&2 echo "$__usage"
  }

  #############################################################
  #   P A R S E   C O M M A N D L I N E   A R G U M E N T S   #
  #############################################################
  # if $1 is not present, just return 0 or 1 depending on ENV_DRYRUN value
  [[ $# -eq 0 ]] && 1>&2 echo "Error: no arguments received." && return 1
  # Credit: Drew Stokes [https://drewstokes.com/bash-argument-parsing]
  # 'shift' keyword: # https://tldp.org/LDP/Bash-Beginners-Guide/html/sect_09_07.html
  PARAMS=""
  while (( "$#" )); do
    case "$1" in
      -h|--help)
        # shellcheck disable=SC1091
        [[ -z "$__usage" ]] && { [[ -f ./usage ]] && . ./usage; } # __usage will already be present if compiled, so only try to source if it is empty
        1>&2 echo "${__usage:-"No help text found! Create ./usage and populate with __usage=\"your text\""}"
        exit 0
        ;;
      -n|--no-verify)
        local PARAM_XACC_NO_VERIFY="TRUE"
        shift
        ;;
      --target|--child-account)
        if [ -n "$2" ] && [ "${2:0:1}" != "-" ]; then
          local PARAM_XACC_TARGET
          PARAM_XACC_TARGET=$2
          shift 2
        else
          message="Error: Argument for $1 is missing"
          if [[ $(type -t "LogError") == function ]]; then
            LogError "$message"
          else
            1>&2 echo "$message"
          fi
          exit 1
        fi
        ;;
      --command)
        if [ -n "$2" ] && [ "${2:0:1}" != "-" ]; then
          local PARAM_XACC_COMMAND
          PARAM_XACC_COMMAND=$2
          shift 2
        else
          message="Error: Argument for $1 is missing"
          if [[ $(type -t "LogError") == function ]]; then
            LogError "$message"
          else
            1>&2 echo "$message"
          fi
          exit 1
        fi
        ;;
      --*=|-*) # unsupported flags
        message="Error: Unsupported flag $1"
        if [[ $(type -t "LogError") == function ]]; then
          LogError "$message"
        else
          1>&2 echo "$message"
        fi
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


  [[ $(type -t "LogVerbose") == function ]] && [[ -z $XACC_QUIET ]] && LogVerbose "Running command: '$PARAM_XACC_COMMAND'"
  [[ $(type -t "LogVerbose") != function ]] && [[ -z $XACC_QUIET ]] && 1>&2 echo "Running command: '$PARAM_XACC_COMMAND'"

  # Todo: add support for if admin role is already assumed.
  if AssumeXACCAdmin; then
    LogInfo "Successfully assumed central cross account admin role."
    LogDebug "PARAM_NO_VERIFY='$PARAM_NO_VERIFY'"
    [[ $PARAM_NO_VERIFY ]] || LogVerb "$(2>&1 aws sts get-caller-identity)"

    ##
    # Do any initial work
    ##
    [[ $PARAM_NO_VERIFY ]] || LogVerbose "Checking identity...$(2>&1 aws sts get-caller-identity)"

    LogInfo "Processing child account '$PARAM_XACC_TARGET'"
    LogInfo "Command to run: $PARAM_XACC_COMMAND"

    # Assume child role and run the command.
    # We run the child assume in a subshell to avoid losing our admin role
    if return_message=$(AssumeXACCChild "$PARAM_XACC_TARGET" && eval $PARAM_XACC_COMMAND); then
      LogInfo "Successfully ran $PARAM_XACC_COMMAND in account $PARAM_XACC_TARGET"
    else
      err="$?"
      LogError "Failed to run $PARAM_XACC_COMMAND in $PARAM_XACC_TARGET. Return code: '$?'. Details, if any: '$return_message'"
      return $err
    fi
    printf '%s\n' "$return_message"
  else
    err="$?"
    LogError "Failed to assume the cross account admin central role. Cannot proceed."
    return "$err"
  fi

}

##
# Function to return json for a permissions policy
# granting List* and Describe* on EC2
##
# shellcheck disable=SC2120 # shellcheck complaining no arguments are passed because the BashDebug references arguments ($*) so just disabling the warning
GetPermsPolicyJSON_EC2_List_Describe() {
  [[ $(type -t "BashDebug") == function ]] && BashDebug "$*" # standard debug header for all functions

  local json
  json=$(cat << HERE
{
    "Version": "2012-10-17",
    "Statement": [
        {
            "Sid": "VisualEditor0",
            "Effect": "Allow",
            "Action": "ec2:List*",
            "Resource": "*"
        },
        {
            "Sid": "VisualEditor1",
            "Effect": "Allow",
            "Action": "ec2:Describe*",
            "Resource": "*"
        }
    ]
}
HERE
  )
  echo "$json"

}

##
# Function to return json for a trust policy
# allowing the AWS EC2 service to assume the role.
##
# shellcheck disable=SC2120 # shellcheck complaining no arguments are passed because the BashDebug references arguments ($*) so just disabling the warning
GetTrustPolicyJSON_EC2_Service() {
  [[ $(type -t "BashDebug") == function ]] && BashDebug "$*" # standard debug header for all functions

  local json
  json=$(cat << HERE
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "",
      "Effect": "Allow",
      "Principal": {
        "Service": "ec2.amazonaws.com"
      },
      "Action": "sts:AssumeRole"
    }
  ]
}
HERE
  )
  echo "$json"

}

##
# Function to return json for a permissions policy
# granting List* and Describe* on EC2
##
GetPermsPolicyJSON_FullAdmin() {
  [[ $(type -t "BashDebug") == function ]] && BashDebug "$*" # standard debug header for all functions

  local json
  json=$(cat << HERE
{
    "Version": "2012-10-17",
    "Statement": [
        {
            "Effect": "Allow",
            "Action": "*",
            "Resource": "*"
        }
    ]
}
HERE
  )
  echo "$json"

}

##
# Function to return json for a permissions policy
# allowing sts assume role on a specific target ARN
##
GetPermsPolicyJSON_AllowAssumeRole_SpecificARN() {
  [[ $(type -t "BashDebug") == function ]] && BashDebug "$*" # standard debug header for all functions

  local arn
  local json

  arn=${1:?"${FUNCNAME[0]} requires an arn as \$1!"}

  json=$(cat << HERE
{
    "Version": "2012-10-17",
    "Statement": [
        {
            "Sid": "VisualEditor0",
            "Effect": "Allow",
            "Action": "sts:AssumeRole",
            "Resource": [
                "$arn"
            ]
        }
    ]
}
HERE
  )
  echo "$json"

}

# Takes a bash array and returns it in json
# Adapted from https://stackoverflow.com/a/26809278
# Spaces NOT supported in array members but we don't need that since our users will be
# in the format of an AWS arn which has no spaces.
ArrayToJSON() {
  [[ $(type -t "BashDebug") == function ]] && BashDebug "$*" # standard debug header for all functions

  while [ $# -gt 0 ]; do
    x=${1//\\/\\\\}
    echo -n \"${x//\"/\\\"}\"

    [ $# -gt 1 ] && echo -n ', '
    shift
  done
  echo ''
}

##
# Function to return json for a permissions policy
# allowing sts assume role on a specific target ARN
##
GetTrustPolicyJSON_AllowAssumeRole_OneOrMoreArns() {
  [[ $(type -t "BashDebug") == function ]] && BashDebug "$*" # standard debug header for all functions

  local arnlist
  # shellcheck disable=SC2206 # no time to learn mapfile right now
  arnlist=(${1:?"${FUNCNAME[0]} requires one or more arns as \$1!"})

  local json
  json=$(cat << HERE
{
    "Version": "2012-10-17",
    "Statement": [
        {
            "Sid": "Statement1",
            "Effect": "Allow",
            "Principal": {
                "AWS": [
                   $(ArrayToJSON "${arnlist[*]}")
                ]
            },
            "Action": [
                "sts:AssumeRole"
            ]
        }
    ]
}
HERE
  )
  echo "$json"

}

##
# Function to return json for a Trust policy
# allowing a specific account ID to assume this role
##
GetTrustPolicyJSON_AllowAssumeRole_SpecificAccount() {
  [[ $(type -t "BashDebug") == function ]] && BashDebug "$*" # standard debug header for all functions

  local accountid
  local json

  accountid=${1:?"${FUNCNAME[0]} requires an accountid as \$1!"}

  json=$(cat << HERE
{
    "Version": "2012-10-17",
    "Statement": [
        {
            "Effect": "Allow",
            "Principal": {
                "AWS": "arn:aws:iam::${accountid}:root"
            },
            "Action": "sts:AssumeRole",
            "Condition": {}
        }
    ]
}
HERE
  )
  echo "$json"

}

###########################################################################
# FUNCTION:
#   CheckRoleExists
# DESCRIPTION:
#   Takes a role name as a string and checks in the currently authenticated
#   account whether or not the role exists.
# RETURN CODES
#   0   role exists
#   1   role doesn't exist
#   >1  something else (probably an error with the aws command)
#--------------------------------------------------------------------------
CheckRoleExists() {
  [[ $(type -t "BashDebug") == function ]] && BashDebug "$*" # standard debug header for all functions

  local rolename
  rolename=${1:?"${FUNCNAME[0]} requires the name of the role to check as \$1!"}

  LogVerb "Checking if $rolename exists."
  if role_arn=$(2>/dev/null aws iam get-role --role-name "$rolename" | jq .Role.Arn -r); then
    LogVerb "Role '$rolename' already exists. Returning arn on stdout..."
    echo "$role_arn"
  else
    LogVerb "Role '$rolename' doesn't exist. "
    return 1
  fi
}

###########################################################################
# FUNCTION:
#   OutputToJson
# DESCRIPTION:
#   Takes a json string and writes it to file, verifying it wrote ok.
# RETURN CODES
#   66      policy written to file doesn't match that generated
#   67      recieved too many arguments.
#--------------------------------------------------------------------------
OutputToJson() {
  [[ $(type -t "BashDebug") == function ]] && BashDebug "$*" # standard debug header for all functions

  perms_policy="${1:?"OutputToJson needs an argument"}"
  policy_output_file="${2:?"OutputToJson needs an an outputfilename as \$2"}"

  if [[ -n "$3" ]]; then
    1>&2 echo "OutputToJson only takes 2 arguments!. Received $3 as third argument."
    return 67
  fi

  echo "$perms_policy" > $policy_output_file
  if [[ "$perms_policy" != "$(cat $policy_output_file)" ]]; then
    message="Something went wrong - the policy we generated isn't matching what we wrote to $policy_output_file"
    [[ $(type -t "LogError") == function ]] && LogError "$message" || 1>&2 echo "$0: $message"
    return 66
  fi
}

###########################################################################
# FUNCTION:
#   AttachPermsPolicyToCentralRole
# ILLUSTRATION:
#   central role <- inline permissions policy -> assume child account role
#       ^--------------------^ this function attaches these
# DESCRIPTION:
#   Generate the permissions policy to place onto the central account role
#   The policy is the same for every account except for the account id
# INPUTS
#     all inputs are optional with the following exception:
#     if child_policy_arn is not provided, child_account_id and child_policy_name must both be provided so that the arn can be constructed
#
#   child_account_id:   the account id for the child account to be referenced in the policy
#     example: 123456789876
#   central_role_arn:   the arn for the role to which this policy should be attached
#     defaults to:  arn:aws:iam::222222222222:role/devops-inventory-role
# OUTPUTS
#   none
# RETURN CODES
#   0       success
#   other   some error resulting from operations, most likely from aws cli
#--------------------------------------------------------------------------
AttachPermsPolicyToCentralRole () {
  [[ $(type -t "BashDebug") == function ]] && BashDebug "$*" # standard debug header for all functions

  ##
  # Prep variables
  ##
  # setup folders
  json_outdir="./out/json_policies"
  test -d "$json_outdir" || mkdir -p "${json_outdir}"
  # child account stuff
  child_account_id=${child_account_id:-"123456789"}
  child_policy_name=${child_policy_name:-"devops-inventory-allow-EC2-read-from-ops-acc"}
  child_policy_arn=${child_policy_arn:-"arn:aws:iam::$child_account_id:role/$child_policy_name"}
  # central account stuff
  central_role_arn=${central_role_arn:-"arn:aws:iam::222222222222:role/devops-inventory-role"}
  role_name=${role_name:-"devops-inventory-role"}
  policy_name=${policy_name:-"devops-ec2-inv-allow-ops-assume-${child_account_id}"}
  policy_output_file=${policy_output_file:-"${json_outdir}/$policy_name.json"}

  ##
  # Generate the policy
  ##
  # generate json
  perms_policy=$(cat << HERE
{
    "Version": "2012-10-17",
    "Statement": [
        {
            "Sid": "VisualEditor0",
            "Effect": "Allow",
            "Action": "sts:AssumeRole",
            "Resource": [
                "$child_policy_arn"
            ]
        }
    ]
}
HERE
  )

  # output the policy json to file to supply to --policy-document later
  if ! OutputToJson "$perms_policy" "$policy_output_file"; then
    return $?
  fi
  # echo "$perms_policy" > $policy_output_file
  # if [[ "$perms_policy" != "$(cat $policy_output_file)" ]]; then
  #   message="Something went wrong - the policy we generated isn't matching what we wrote to $policy_output_file"
  #   [[ $(type -t "LogError") == function ]] && LogError "$message" || echo "$0: $message"
  #   return 66
  # fi

  ##
  # Apply the policy to the role
  ##
  # generate the command
  command="aws iam put-role-policy --role-name $role_name --policy-name $policy_name --policy-document $policy_output_file"
  # run the command (using the DryRun helper function if present)
  [[ $(type -t "DryRun") == function ]] && DryRun "$command" || { echo "$0: running: $command"; eval "$command"; }

}

###########################################################################
# FUNCTION:
#   CreateRoleInChildAccountAndAttachPolicy
# ILLUSTRATION:
#   central role <- inline permissions policy -> assume child account role
#                             this function creates this ^-------^-------^
# DESCRIPTION:
#   Generate the permissions policy to place onto the child account role
#   The policy is the same for every account since it is just referencing
#   the central account.
#   The role name is also the same for every account.
# USAGE:
#   1. Authenticate to AWS (e.g. by exporting temporary access creds as environment variables)
#   2. source this script (source roles_helper_functions.sh)
#   3. Run this function (CreateRoleInChildAccountAndAttachPolicy)
#   4. Proceed to the next account (repeat steps 1-3)
# INPUTS
#   none
# OUTPUTS
#   arn for the created role. This needs to be saved to use with the other function, attach policy to central role.
# RETURN CODES
#   0       success
#   other   some error resulting from operations, most likely from aws cli
#--------------------------------------------------------------------------
CreateRoleInChildAccountAndAttachPolicy () {

  [[ $(type -t "BashDebug") == function ]] && BashDebug "$*" # standard debug header for all functions

  # setup folders
  json_outdir="./out/json_policies"
  test -d "$json_outdir" || mkdir -p "${json_outdir}"
  # role & account details
  role_name="devops-inventory-allow-EC2-read-from-ops-acc" # this doesn't change
  # trust policy stuff
  trust_policy_name=${trust_policy_name:-"devops-inventory-allow-ops-assume"} # this also doesn't change
  trust_policy_output_file=${trust_policy_output_file:-"${json_outdir}/trust_policy_$trust_policy_name.json"} # therefore this also doesn't change
  # perms policy stuff
  perms_policy_name=${perms_policy_name:-"devops-inventory-allow-EC2-read"} # this also doesn't change
  perms_policy_output_file=${perms_policy_output_file:-"${json_outdir}/perms_policy_$perms_policy_name.json"} # therefore this also doesn't change

  ##
  # Generate the trust policy
  # 222222222222 is the Operations account
  ##
  # generate json
  ops_account_id="222222222222"
  trust_policy_json=$(GetTrustPolicyJSON_AllowAssumeRole_SpecificAccount $ops_account_id)

  # output the policy json to supply to --policy-document later
  if ! OutputToJson "$trust_policy_json" "$trust_policy_output_file"; then
    return $?
  fi

  ##
  # Generate the permissions policy allowing the role to Describe* and List* EC2
  ##
  # generate json
  perms_policy_json=$(GetPermsPolicyJSON_EC2_List_Describe)

  # output the policy json to file to supply to --policy-document later
  if ! OutputToJson "$perms_policy_json" "$perms_policy_output_file"; then
    return $?
  fi

  ##
  # Create the role using the trust policy json file
  ##
  # TODO: logic to check if role already exists
  command="aws iam create-role --role-name $role_name --assume-role-policy-document file://$trust_policy_output_file"
  1>&2 echo "Attempting '$command'"
  # gather the response in a variable to stop the operation pausing (only applies on successful creation - aws returns some json describing the new role)
  response=$(eval $command 2>"./out/errors/role-setup_${role_name}_$current_account_id.log")
  current_account_id=${child_account_id:-$(aws sts get-caller-identity | jq .Account -r)}
  new_role_arn="arn:aws:iam::$current_account_id:role/$role_name"

  # output the results to json (for future review or troubleshooting)
  echo "$response" > "./out/results/${role_name}_${current_account_id}.json"
  # and output stdout (for use by other functions on the pipeline)
  echo "$new_role_arn"

  # Attach the inline permissions policy to the role
  command="aws iam put-role-policy --role-name $role_name --policy-name $perms_policy_name --policy-document file://$perms_policy_output_file"
  1>&2 echo "Attempting '$command'"
  eval $command 2>"./out/errors/role-setup_${role_name}_$current_account_id.log"

}

###########################################################################
# FUNCTION:
#   CheckAWSAuth
# DESCRIPTION:
#   Checks to see if we are authenticated to AWS
# USAGE:
#   1. Authenticate to AWS (e.g. by exporting temporary access creds as environment variables)
#   2. source this script (source roles_helper_functions.sh)
#   3. Run this function
#      CheckAWSAuth
# INPUTS
#   None
# OUTPUTS
#   current_accound_id  the id of the currently authenticated account, if any.
# RETURN CODES
#   0       We have appropriate credentials and can authenticate to aws
#   127     aws cli binary does not exist on this machine
#   253     Unable to locate credentials. You can configure credentials by running "aws configure".
#   >1      Other errors: not logged in OR issue from aws command itself
#--------------------------------------------------------------------------
# shellcheck disable=SC2120 # stop shellcheck complaining that no arguments are passed to this function
CheckAWSAuth () {
  [[ $(type -t "BashDebug") == function ]] && BashDebug "$*" # standard debug header for all functions

  local message
  if message=$(2>&1 aws sts get-caller-identity); then
    LogDebug "aws sts get-caller-identity returned: $message"
    current_account_id=$(echo "$message" | jq .Account -r)
    LogVerb "Current authenticated account ID is $current_account_id."
    echo "$current_account_id"
    return 0
  else
    err="$?"
    # This is a warning and not an error because CheckAWSAuth could be called to simply
    # check which account or role we're authenticated against, before logging in with a profile
    LogWarn "AUTH FAILURE: aws sts get-caller-identity response will be on next line: $message"
    return $err
  fi
}

###########################################################################
# FUNCTION:
#   CreateRole
# DESCRIPTION:
#   Generic function to create a role with a certain trust policy, and
#   optionally attach a permissions policy, both provided as arguments.
# USAGE:
#   1. Authenticate to AWS (e.g. by exporting temporary access creds as environment variables)
#   2. source this script (source roles_helper_functions.sh)
#   3. Generate your json for the trust policy and also the permissions policy
#   3. Run this function and provide it the necessary args
#      CreateRole --role-name MyRoleName --perms-policy-json "$string_of_json" --trust-policy-json "$string_of_json"
# INPUTS
#   role name
#   permissions policy json
#   trust policy json
# OUTPUTS
#   [stdout]  arn for the created role
#   [file]    full json response for the created role
#   [file]    any errors received from the aws commands on stderr
# RETURN CODES
#   0       success
#   other   some error resulting from operations, most likely from aws cli
#--------------------------------------------------------------------------
CreateRole () {
  [[ $(type -t "BashDebug") == function ]] && BashDebug "$*" # standard debug header for all functions

  local __version
  __version="2.0.0"

  #############################################################
  #   P A R S E   C O M M A N D L I N E   A R G U M E N T S   #
  #############################################################
  # Credit: Drew Stokes [https://drewstokes.com/bash-argument-parsing]
  # 'shift' keyword: # https://tldp.org/LDP/Bash-Beginners-Guide/html/sect_09_07.html
  PARAMS=""
  while (( "$#" )); do
    case "$1" in
      -h|--help)
          # shellcheck disable=SC1091
          [[ -z "$__usage" ]] && { [[ -f ./usage ]] && . ./usage; } # __usage will already be present if compiled, so only try to source if it is empty
          1>&2 echo "${__usage:-"No help text found! Create ./usage and populate with __usage=\"your text\""}"
          exit 0
          ;;
      # -d|--dryrun)
      #     export ENV_DRYRUN=TRUE
      #     shift
      #     ;;
      -r|--role-name)
          if [ -n "$2" ] && [ "${2:0:1}" != "-" ]; then
            PARAM_ROLENAME=$2
            shift 2
          else
            1>&2 echo "Error: Argument for $1 is missing"
            exit 1
          fi
          ;;
      --perms-policy-json)
          if [ -n "$2" ] && [ "${2:0:1}" != "-" ]; then
            PARAM_PERMS_POLICY_JSON=$2
            shift 2
          else
            1>&2 echo "Error: Argument for $1 is missing"
            exit 1
          fi
          ;;
      --perms-policy-name)
          if [ -n "$2" ] && [ "${2:0:1}" != "-" ]; then
            PARAM_PERMS_POLICY_NAME=$2
            shift 2
          else
            1>&2 echo "Error: Argument for $1 is missing"
            exit 1
          fi
          ;;
      --trust-policy-json)
          if [ -n "$2" ] && [ "${2:0:1}" != "-" ]; then
            PARAM_TRUST_POLICY_JSON=$2
            shift 2
          else
            1>&2 echo "Error: Argument for $1 is missing"
            exit 1
          fi
          ;;
      --trust-policy-name)
          if [ -n "$2" ] && [ "${2:0:1}" != "-" ]; then
            PARAM_TRUST_POLICY_NAME=$2
            shift 2
          else
            1>&2 echo "Error: Argument for $1 is missing"
            exit 1
          fi
          ;;
      --version)
          # echo the version of the program. this is defined at the top of the file if compiled
          [[ -n $__version ]] && echo "$__version"
          exit 0
          ;;
      --*=|-*) # unsupported flags
          1>&2 echo "Error: Unsupported flag $1"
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

  ##
  # Stage the trust policy file
  ##
  # setup folders
  json_outdir="./out/json_policies"
  test -d "$json_outdir" || mkdir -p "${json_outdir}"
  # temporary staging filenames (the aws command needs a physical file sadly and cannot take json on the commandline)
  trust_policy_output_file=${trust_policy_output_file:-"${json_outdir}/trust_policy_${PARAM_TRUST_POLICY_NAME:?"Please provide a trust policy name"}.json"}
  # output the policy json to supply to --policy-document later
  if ! OutputToJson "$PARAM_TRUST_POLICY_JSON" "$trust_policy_output_file"; then
    return $?
  fi

  ##
  # Create the role using the trust policy json file
  ##
  # TODO: logic to check if role already exists
  command="aws iam create-role --role-name $PARAM_ROLENAME --assume-role-policy-document file://$trust_policy_output_file"
  LogInfo "Attempting '$command'"
  # gather the response in a variable to stop the operation pausing (only applies on successful creation - aws returns some json describing the new role)
  response=$(eval $command ) #2>"./out/errors/role-setup_${PARAM_ROLENAME}_$current_account_id.log")
  err=$?
  current_account_id=${account_id:-$(aws sts get-caller-identity | jq .Account -r)}
  new_role_arn="arn:aws:iam::$current_account_id:role/$PARAM_ROLENAME"

  # output the results to json (for future review or troubleshooting)
  echo "$response" > "./out/results/${PARAM_ROLENAME}_${current_account_id}.json"
  # and output stdout (for use by other functions on the pipeline)
  if [[ $err -eq 0 ]]; then
    echo "$new_role_arn"
  fi

  ##
  # Attach the inline permissions policy to the role
  ##
  if [[ -n $PARAM_PERMS_POLICY_NAME ]]; then

    ##
    # Stage the permissions policy file
    ##
    # setup folders
    json_outdir="./out/json_policies"
    test -d "$json_outdir" || mkdir -p "${json_outdir}"
    perms_policy_output_file=${perms_policy_output_file:-"${json_outdir}/perms_policy_${PARAM_PERMS_POLICY_NAME:?"Please provide a perms policy name"}.json"}
    # output the policy json to file to supply to --policy-document later
    if ! OutputToJson "$PARAM_PERMS_POLICY_JSON" "$perms_policy_output_file"; then
      err="$?"
      LogWarning "Some issue with outputting to json. Returning error code of $err"
      return $err
    fi

    # attach the permissions policy
    LogInfo "Attaching policy $PARAM_PERMS_POLICY_NAME to role $PARAM_ROLENAME"
    LogVerbose "Policy json:\n $(cat "$perms_policy_output_file")"
    command="aws iam put-role-policy --role-name $PARAM_ROLENAME --policy-name $PARAM_PERMS_POLICY_NAME --policy-document file://$perms_policy_output_file"
    LogInfo "Attempting '$command'"
    eval $command #2>"./out/errors/attach_policy_${PARAM_ROLENAME}_$current_account_id.log"
  else
    LogInfo "$0: No policy name provided, not attaching a permissions policy. This is normal in situations where you wish to attach a policy later."
  fi

}


##
# Function which assumes the cross account admin central role
##
# shellcheck disable=SC2120
AssumeXACCAdmin () {
  [[ $(type -t "BashDebug") == function ]] && BashDebug "$*" # standard debug header for all functions

  if CheckAWSAuth 1>&2; then
    # For a slight speed improvement, add --no-verify.
    # Since we will only be assuming the XACCAdmin role once (usually) it's not a big improvement.
    if AssumeRole --role-arn "${XACC_CENTRAL_ROLE_ARN:?not set}" --session-name "crossaccountadmin"; then
      LogVerb "Successfully assumed the xacc central role"
    else
      return $?
    fi
  else
    LogError "AWS credentials missing or invalid (maybe expired). Expected current valid credentials for the XACC Central Account ($XACC_CENTRAL_ACCOUNT_ID)."
    return 1
  fi

}

##
# Function which assumes a particular cross account admin child role
# Prerequisites:
#   1. xacc admin central role already assumed.
# Inputs:
#   $1  the account id of the xacc child to assume
#       the xacc child arn will be constructed using this.
##
AssumeXACCChild () {
  [[ $(type -t "BashDebug") == function ]] && BashDebug "$*" # standard debug header for all functions

  local xacc_child_account_id
  xacc_child_account_id=${1:?"${FUNCNAME[0]} requires an argument"} || return 1
  xacc_child_role_arn="arn:aws:iam::${xacc_child_account_id}:role/${XACC_CHILD_ROLE_NAME:?not set}" # xacc_child_role_name  received from calling function

  # note: --no-verify is optional, it improves speed when iterating through many accounts. See AssumeRole --help for more info.
  if AssumeRole --no-verify --role-arn "$xacc_child_role_arn" --session-name "crossaccountadmin"; then
    LogVerb "Successfully assumed the xacc child role"
  else
    return $?
  fi

}

##
# DESCRIPTION
#  Test a single child account to see if everything is setup correctly for cross account admin
#  This function gets called by TestAll. TestAll handles looping through multiple accounts.
#   1. Assume $CENTRAL_ROLE_NAME
#   2. Assume $child_role_arn
#   3. Run a non-destructive command that normally requires admin permissions
##
TestSetup () {
  [[ $(type -t "BashDebug") == function ]] && BashDebug "$*" # standard debug header for all functions

  local target_account_id_to_test child_role_arn
  target_account_id_to_test=${1:?"${FUNCNAME[0]} requires the id of the target account \$1!. Did you forget --target-child-account VALUE?"}

  # construct the arns based on the information we know (we can do this because
  # we always name the role the same in each child account, so the only differece is the account IDs)
  central_role_arn=${XACC_CENTRAL_ROLE_ARN:?not set}
  child_role_arn="arn:aws:iam::${target_account_id_to_test}:role/devops-cross-account-admin-child-role"

  # check if we have credentials and that they're valid (doesn't check permissions)
  if [[ -z $PARAM_NO_VERIFY ]]; then
    LogVerbose "Checking AWS credentials..."
    if ! id=$(CheckAWSAuth); then
      LogError "AWS credentials missing or invalid (possibly expired)."
      exit 2
    fi
  fi

  ##
  # Attempt to assume the central role
  # Requires appropriate credentials present in the environment
  # i.e., grab your own temp creds for the central ControlTower account from your SSO provider
  # then run TestSetup
  if AssumeRole --no-verify --role-arn "$central_role_arn" --session-name "crossaccountadmin"; then
    # echo $AWS_ACCESS_KEY_ID # debugging
    # echo $AWS_SECRET_ACCESS_KEY # debugging
    # echo $AWS_SESSION_TOKEN # debugging

    # attempt to assume the child role using the central role
    if AssumeRole --role-arn "$child_role_arn"; then

      LogInfo "Successfully assumed child role. "
      if [[ -z $PARAM_NO_VERIFY ]]; then
        # call aws ec2 command for each account
        command="aws ec2 describe-instances --region ap-southeast-2"
        # echo $command # debugging
        LogInfo "Running '$command' to test child role configuration..."
        if json=$(eval "$command"); then
          LogVerb "$(echo "$json" | jq .KEYS)"
          LogInfo "Successfully ran command as child role $child_role_arn"
        else
          LogWarn "Successfully assumed child role but failed to run command '$command' as role $child_role_arn. This may not be fatal - check your setup."
          return 0
        fi
      fi
    else
      LogError "Succeeded with central role assume, but failed to assume child role $child_role_arn"
      return 1
    fi
  else
    LogError "Failed to assume the central role $central_role_arn"
    return 1
  fi
}

##
# Loops through the list of managed accounts and runes TestSetup on each one
##
# shellcheck disable=SC2120
TestAll () {
  [[ $(type -t "BashDebug") == function ]] && BashDebug "$*" # standard debug header for all functions
  local batch_depth
  batch_depth=${1:-${PARAM_BATCH_DEPTH}}
  LogDebug 'Using \$MANAGED_ACCOUNTS, which has contents: '"${MANAGED_ACCOUNTS[*]:?not set}"
  LogInfo "Testing ${#MANAGED_ACCOUNTS[@]} accounts (using MANAGED_ACCOUNTS variable defined by parent script)."

  LogVerb "Checking that we are authenticated with central account before starting..."
  LogVerb "Note: central account ID must be set in XACC_CENTRAL_ACCOUNT_ID. This is not optional."
  local id child_account_id
  if id=$(CheckAWSAuth); then
    if [[ "$id" != "${XACC_CENTRAL_ACCOUNT_ID:?Please set this variable at the top of your script.}" ]]; then
      LogError "Current credentials are for account: '$id'. Please authenticate with central account ($XACC_CENTRAL_ACCOUNT_ID) creds for this test."
    else
      LogVerb "Success - current authenticated account ($id) matches central account ID ($XACC_CENTRAL_ACCOUNT_ID)"
      # loop through each managed account
      local i=0
      for child_account_id in "${MANAGED_ACCOUNTS[@]:?notset}"; do
        LogDebug "Start processing on $child_account_id"
        local previous_loglevel=${ENV_LOGLEVEL}
        export ENV_LOGLEVEl=warn
        if result=$(2>&1 ENV_LOGLEVEL=warn TestSetup "$child_account_id"); then # we have to run TestSetup in a subshell so that it doesn't override the assumed central role in this shell
          LogInfo "$child_account_id Passed"
          LogVerbose "result messages (if any): '$result"
        else
          LogError "$child_account_id Failed"
          LogVerbose "result messages (if any): '$result"
        fi
        export ENV_LOGLEVEL=$previous_loglevel

        (( ++i ))
        # exit loop if we've reached the required depth
        if [[ $batch_depth -gt 0 ]]; then
          if [[ $i -ge $batch_depth ]]; then
            LogVerbose "Have reached the loop limit ($batch_depth) passed to us on the commandline. Breaking from the loop"
            break
          fi
        fi
      done
    fi
  else
    LogError "AWS credentials missing or invalid (maybe expired)"
  fi
}
