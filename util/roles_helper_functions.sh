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
#   -r|--role-arn       the arn of the role to be assumed
#   [-p|--profile]      profile name (must reside in ~/.aws/credentials) optional, only required when there is no default profile defined.
#   [-s|--session-name] an arbitrary label to identify the session
#   [-n|--no-verify]    skip the get-caller-identity check after assuming
# OUTPUTS
#   [env]     exports AWS_ACCESS_KEY_ID, AWS_SECRET_ACCESS_KEY and AWS_SESSION_TOKEN for the assumed role
# RETURN CODES
#   0         the role is assumed (or already was)
#   other     the aws cli's return code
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
        Optional string to use to use as a label for the session (DEFAULT: mysession-<profile>-<datetime>)

  "
  #############################################################
  #   P A R S E   C O M M A N D L I N E   A R G U M E N T S   #
  #############################################################
  # Everything here is local: AssumeRole is called repeatedly in one shell, and a value
  # left over from an earlier call (a --profile, say) must not leak into the next one.
  local desired_arn="" profile="" session="" no_verify=""
  while (( "$#" )); do
    case "$1" in
      -h|--help)
          1>&2 echo "$__usage"
          return 0
          ;;
      -n|--no-verify)
          no_verify="TRUE"
          shift
          ;;
      -r|--role-arn|-p|--profile|-s|--session-name)
          if [ -n "$2" ] && [ "${2:0:1}" != "-" ]; then
            case "$1" in
              -r|--role-arn) desired_arn=$2 ;;
              -p|--profile) profile=$2 ;;
              -s|--session-name) session=$2 ;;
            esac
            shift 2
          else
            1>&2 echo "${FUNCNAME[0]}: Error: Argument for $1 is missing"
            return 1
          fi
          ;;
      *)
          1>&2 echo "${FUNCNAME[0]}: Error: Unsupported argument $1"
          return 1
          ;;
    esac
  done

  if [[ -z "$desired_arn" ]]; then
    1>&2 echo "${FUNCNAME[0]}: Please provide the arn of the role you wish to assume (--role-arn). See --help"
    return 1
  fi
  # profile is only necessary if not already authenticated (e.g. on an EC2 instance with a role assigned)
  session=${session:-"mysession-${profile}-$(date +"%Y%m%dT%H%M%S")"} # arbitrary label

  ##
  # Check if the role is already assumed.
  # get-caller-identity reports an assumed role as arn:aws:sts::ACCOUNT:assumed-role/NAME/SESSION,
  # never in the arn:aws:iam::ACCOUNT:role/[PATH/]NAME form we're asked for, so compare the
  # account and role name rather than the two strings.
  ##
  local current_arn
  current_arn="$(aws sts get-caller-identity 2>/dev/null | jq -r .Arn)"
  if [[ -n "$current_arn" ]] && [[ "$(RoleArnFromAssumedArn "$current_arn")" == "$(RoleArnWithoutPath "$desired_arn")" ]]; then
    LogVerb "Already authenticated with $desired_arn"
    return 0
  fi

  ##
  # Assume the role
  ##
  local -a command=(aws sts assume-role --role-arn "$desired_arn" --role-session-name "$session")
  [[ -n "$profile" ]] && command+=(--profile "$profile")
  LogVerbose "Calling command '${command[*]}'"

  local json err=0
  if json=$("${command[@]}"); then
    export AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN
    AWS_ACCESS_KEY_ID=$(echo "$json" | jq -r .Credentials.AccessKeyId)
    AWS_SECRET_ACCESS_KEY=$(echo "$json" | jq -r .Credentials.SecretAccessKey)
    AWS_SESSION_TOKEN=$(echo "$json" | jq -r .Credentials.SessionToken)

    # verify
    if [[ -z "$no_verify" ]]; then
      LogVerb "aws sts assume-role command succeeded, but just double checking using get-caller-identity:"
      1>&2 aws sts get-caller-identity || err=$?
    fi
  else
    err=$?
  fi

  return $err
}

##
# RoleArnFromAssumedArn
#   Turns the arn of an assumed-role session into the arn of the role behind it:
#   arn:aws:sts::123456789012:assumed-role/NAME/SESSION -> arn:aws:iam::123456789012:role/NAME
#   Any other arn (a user, a role) is echoed back without its path.
##
RoleArnFromAssumedArn () {
  local arn=${1:-}
  if [[ "$arn" =~ ^arn:([^:]+):sts::([0-9]+):assumed-role/([^/]+)/ ]]; then
    echo "arn:${BASH_REMATCH[1]}:iam::${BASH_REMATCH[2]}:role/${BASH_REMATCH[3]}"
  else
    RoleArnWithoutPath "$arn"
  fi
}

##
# RoleArnWithoutPath
#   arn:aws:iam::123456789012:role/some/path/NAME -> arn:aws:iam::123456789012:role/NAME
#   An assumed-role arn carries no path, so this is the form to compare it with.
##
RoleArnWithoutPath () {
  local arn=${1:-}
  if [[ "$arn" =~ ^(arn:[^:]+:iam::[0-9]+:role/).*/([^/]+)$ ]]; then
    echo "${BASH_REMATCH[1]}${BASH_REMATCH[2]}"
  else
    echo "$arn"
  fi
}

##
# Function: XACC
# Purpose:  A wrapper to streamline running aws commands in managed accounts via role assumption.
# Details:  Assumes the cross(X) ACCount (XACC) admin central role, then uses that to assume the cross account
#           child role. If successful, it runs the provided --command in the assumed child account.
# Dependencies:
#   - AssumeRole, AssumeXACCAdmin, AssumeXACCChild
# Inputs:
#   -t|--target the account ID of the child account in which to run the command
#   -c|--command the command to run, as one quoted string. See __usage for more detail.
# Returns:
#  0 - if the role assumption and command completed successfully
#  otherwise the return code of whichever step failed
# Side effects:
#   The central role is assumed in the CALLING shell (its credentials are exported there), so a
#   second XACC call in the same shell finds it already assumed. The child role is only ever
#   assumed in a subshell, so it never replaces the central role. To leave the caller's
#   credentials untouched altogether, call XACC in a subshell: result=$(XACC ...)
## Usage:
#   XACC --target 123456789012 --command "aws ec2 describe-instances"
#   XACC -t 123456789012 -c "aws s3 ls"
#
#  When working with nested quotation marks it's usually best to put the command in a separate variable first then quote it e.g.
#   command="aws ec2 describe-instances --filters 'Name=tag:Name,Values=my server'"
#   XACC -t 123456789012 -c "$command"
#
#  The command is run with eval, so redirects, pipes and escaped spaces work as they would if typed:
#   XACC -t 123456789012 -c "aws s3 ls my\ bucket | grep 2026 > ./out/listing.txt"
##
XACC () {
  # standard debug header for all functions
  [[ $(type -t "BashDebug") == function ]] && BashDebug "$*"

  local __usage
  __usage="

    -t|--target|--target-account|--child-account 'id'
        The account ID of the child account in which you wish to run the command.

    -c|--command 'quoted command'
        The command you wish to run in the child managed account.

    [-n|--no-verify]
        Indicate you do not wish to verify role assumption by checking 'aws sts get-caller-identity'
        Usually used in bulk scenarios where the extra second time saved is important.

  "

  #############################################################
  #   P A R S E   C O M M A N D L I N E   A R G U M E N T S   #
  #############################################################
  # Errors return rather than exit: this function is often called from an interactive
  # shell the library was sourced into, and exit would close that shell.
  [[ $# -eq 0 ]] && { LogError "${FUNCNAME[0]}: no arguments received. See ${FUNCNAME[0]} --help"; return 1; }
  local target="" xacc_command="" no_verify=""
  while (( "$#" )); do
    case "$1" in
      -h|--help)
        1>&2 echo "$__usage"
        return 0
        ;;
      -n|--no-verify)
        no_verify="TRUE"
        shift
        ;;
      -t|--target|--target-account|--child-account)
        if [ -n "$2" ] && [ "${2:0:1}" != "-" ]; then
          target=$2
          shift 2
        else
          LogError "${FUNCNAME[0]}: Argument for $1 is missing"
          return 1
        fi
        ;;
      -c|--command)
        if [ -n "$2" ] && [ "${2:0:1}" != "-" ]; then
          xacc_command=$2
          shift 2
        else
          LogError "${FUNCNAME[0]}: Argument for $1 is missing"
          return 1
        fi
        ;;
      *)
        LogError "${FUNCNAME[0]}: Unsupported argument $1. See ${FUNCNAME[0]} --help"
        return 1
        ;;
    esac
  done
  [[ -n "$target" ]] || { LogError "${FUNCNAME[0]}: --target is required"; return 1; }
  [[ -n "$xacc_command" ]] || { LogError "${FUNCNAME[0]}: --command is required"; return 1; }

  [[ -z $XACC_QUIET ]] && LogVerbose "Running command: '$xacc_command'"

  local err return_message
  if AssumeXACCAdmin; then
    LogInfo "Successfully assumed central cross account admin role."
    [[ -n "$no_verify" ]] || LogVerbose "Checking identity...$(2>&1 aws sts get-caller-identity)"

    LogInfo "Processing child account '$target'"
    LogInfo "Command to run: $xacc_command"

    # Assume child role and run the command.
    # We run the child assume in a subshell to avoid losing our admin role
    if return_message=$(AssumeXACCChild "$target" && eval "$xacc_command"); then
      LogInfo "Successfully ran $xacc_command in account $target"
    else
      err=$?
      LogError "Failed to run $xacc_command in $target. Return code: '$err'. Details, if any: '$return_message'"
      return $err
    fi
    printf '%s\n' "$return_message"
  else
    err=$?
    LogError "Failed to assume the cross account admin central role. Cannot proceed."
    return $err
  fi
}

##
# Function to return json for a trust policy
# allowing the AWS EC2 service to assume the role.
#
# Purpose: mints the trust policy for an EC2 instance-profile role, so you can run
#   xacc/bootstrap from an EC2 instance and let it authenticate via IMDS. That way you
#   don't have to paste SSO creds or keep long-lived keys around, and the credentials
#   rotate themselves. The instance role then becomes the principal that assumes the
#   central xacc role. Pairs nicely with CheckEC2Instance.
#   Note: this is library API, so it won't have a caller inside this repo. That's expected.
#   See README "Building your own least-privilege role".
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
# granting full admin (all actions on all resources)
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

# Takes its arguments and returns them as the members of a json array (without the brackets):
#   ArrayToJSON "${my_array[@]}"   ->   "a", "b", "c"
# Pass the array expanded with [@]. With [*] in quotes the whole array arrives as ONE argument
# and comes out as one json string.
# Adapted from https://stackoverflow.com/a/26809278
ArrayToJSON() {
  [[ $(type -t "BashDebug") == function ]] && BashDebug "$*" # standard debug header for all functions

  local x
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

  # Accepts the arns as separate arguments, or as one space-separated string (the older calling
  # style). Either way each arn becomes its own json string - joined into one string, IAM would
  # read "arn1 arn2" as a single, malformed principal.
  local -a arnlist
  read -r -a arnlist <<< "$*"
  [[ ${#arnlist[@]} -gt 0 ]] || { 1>&2 echo "${FUNCNAME[0]} requires one or more arns"; return 1; }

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
                   $(ArrayToJSON "${arnlist[@]}")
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
  # Two steps, not a pipe: without pipefail a pipe returns jq's status, and jq succeeds on
  # empty input - so a missing role would read as an existing one with an empty arn.
  local json role_arn
  if json=$(2>/dev/null aws iam get-role --role-name "$rolename") \
     && role_arn=$(jq -r .Role.Arn <<< "$json") && [[ -n "$role_arn" && "$role_arn" != "null" ]]; then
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

  local perms_policy policy_output_file message
  perms_policy="${1:?"OutputToJson needs an argument"}"
  policy_output_file="${2:?"OutputToJson needs an an outputfilename as \$2"}"

  if [[ -n "$3" ]]; then
    1>&2 echo "OutputToJson only takes 2 arguments!. Received $3 as third argument."
    return 67
  fi

  echo "$perms_policy" > "$policy_output_file"
  if [[ "$perms_policy" != "$(cat "$policy_output_file")" ]]; then
    message="Something went wrong - the policy we generated isn't matching what we wrote to $policy_output_file"
    [[ $(type -t "LogError") == function ]] && LogError "$message" || 1>&2 echo "$0: $message"
    return 66
  fi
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

  local message err current_account_id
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

  #############################################################
  #   P A R S E   C O M M A N D L I N E   A R G U M E N T S   #
  #############################################################
  # All local, and errors return rather than exit: see XACC for why.
  local rolename="" perms_policy_json="" perms_policy_name="" trust_policy_json="" trust_policy_name=""
  while (( "$#" )); do
    case "$1" in
      -h|--help)
          1>&2 echo "CreateRole --role-name NAME --trust-policy-name NAME --trust-policy-json JSON [--perms-policy-name NAME --perms-policy-json JSON]"
          return 0
          ;;
      -r|--role-name|--perms-policy-json|--perms-policy-name|--trust-policy-json|--trust-policy-name)
          if [ -n "$2" ] && [ "${2:0:1}" != "-" ]; then
            case "$1" in
              -r|--role-name) rolename=$2 ;;
              --perms-policy-json) perms_policy_json=$2 ;;
              --perms-policy-name) perms_policy_name=$2 ;;
              --trust-policy-json) trust_policy_json=$2 ;;
              --trust-policy-name) trust_policy_name=$2 ;;
            esac
            shift 2
          else
            LogError "${FUNCNAME[0]}: Argument for $1 is missing"
            return 1
          fi
          ;;
      *)
          LogError "${FUNCNAME[0]}: Unsupported argument $1"
          return 1
          ;;
    esac
  done
  [[ -n "$rolename" ]] || { LogError "${FUNCNAME[0]}: --role-name is required"; return 1; }
  [[ -n "$trust_policy_name" ]] || { LogError "${FUNCNAME[0]}: --trust-policy-name is required"; return 1; }
  [[ -n "$trust_policy_json" ]] || { LogError "${FUNCNAME[0]}: --trust-policy-json is required"; return 1; }

  ##
  # Stage the trust policy file
  # (the aws command needs a physical file and cannot take the json on the commandline)
  ##
  local json_outdir="./out/json_policies" results_outdir="./out/results"
  mkdir -p "$json_outdir" "$results_outdir"
  local trust_policy_output_file="${json_outdir}/trust_policy_${trust_policy_name}.json"
  OutputToJson "$trust_policy_json" "$trust_policy_output_file" || return $?

  ##
  # Create the role using the trust policy json file
  ##
  local -a command=(aws iam create-role --role-name "$rolename" --assume-role-policy-document "file://$trust_policy_output_file")
  LogInfo "Attempting '${command[*]}'"
  # gather the response in a variable to stop the operation pausing (aws returns some json describing the new role)
  local response err current_account_id new_role_arn
  response=$("${command[@]}")
  err=$?
  current_account_id=${account_id:-$(aws sts get-caller-identity | jq .Account -r)}
  new_role_arn="arn:aws:iam::$current_account_id:role/$rolename"

  # output the results to json (for future review or troubleshooting)
  echo "$response" > "${results_outdir}/${rolename}_${current_account_id}.json"
  if [[ $err -ne 0 ]]; then
    LogError "Failed to create role '$rolename' (aws returned $err). Not attaching a permissions policy."
    return $err
  fi
  # output the arn on stdout (for use by other functions on the pipeline)
  echo "$new_role_arn"

  ##
  # Attach the inline permissions policy to the role
  ##
  if [[ -n $perms_policy_name ]]; then
    local perms_policy_output_file="${json_outdir}/perms_policy_${perms_policy_name}.json"
    if ! OutputToJson "$perms_policy_json" "$perms_policy_output_file"; then
      err=$?
      LogWarn "Some issue with outputting to json. Returning error code of $err"
      return $err
    fi

    LogInfo "Attaching policy $perms_policy_name to role $rolename"
    LogVerbose "Policy json:\n $(cat "$perms_policy_output_file")"
    command=(aws iam put-role-policy --role-name "$rolename" --policy-name "$perms_policy_name" --policy-document "file://$perms_policy_output_file")
    LogInfo "Attempting '${command[*]}'"
    "${command[@]}"
  else
    LogInfo "No policy name provided, not attaching a permissions policy. This is normal in situations where you wish to attach a policy later."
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

###########################################################################
# FUNCTION:
#   GenerateAwsConfig
# DESCRIPTION:
#   Emit ~/.aws/config profile blocks for the whole xacc role chain to stdout.
#   The aws cli can chain role assumption natively, via role_arn + source_profile,
#   so `aws --profile xacc-<accountid> ...` does the central -> child assumption for
#   you, the same as the XACC and Assume* functions do by hand, but without re-pasting
#   credentials each time.
#   This emits only the chain (the central hop and one profile per managed account).
#   It does NOT assume how you authenticate to the central account: the source_profile
#   it references is yours to define, using whatever credentials you have for that
#   account (IAM access keys, an SSO profile, environment credentials, an instance
#   role). The accounts do not need to share an AWS Organization, Control Tower, or
#   SSO; they only need the trust into the central account that the bootstrapper sets up.
#   This doesn't modify deployed roles/trust/policies, it's just an additional
#   method of doing things.
# USAGE:
#   GenerateAwsConfig [source-profile] [region]
#   Review the output, then append to your config:
#     bash bootstrap.sh --gen-aws-config >> ~/.aws/config
# INPUTS:
#   $1  [optional] source profile name: the profile that authenticates you to the
#       central account, which you define yourself (DEFAULT: xacc-central-base)
#   $2  [optional] region (DEFAULT: ap-southeast-2)
# REQUIRES (from environment / bootstrap.env):
#   XACC_CENTRAL_ACCOUNT_ID, XACC_CENTRAL_ROLE_ARN, MANAGED_ACCOUNTS[]
# OUTPUTS:
#   [stdout]  the profile blocks (clean - all logs go to stderr)
#--------------------------------------------------------------------------
GenerateAwsConfig() {
  [[ $(type -t "BashDebug") == function ]] && BashDebug "$*" # standard debug header for all functions

  local source_profile region
  source_profile=${1:-xacc-central-base}
  region=${2:-ap-southeast-2}

  cat <<EOF
# The '$source_profile' profile (the source_profile below) is the one that authenticates
# you to the central account ($XACC_CENTRAL_ACCOUNT_ID). Define it yourself, using whatever
# credentials you have for that account: IAM access keys in ~/.aws/credentials, an SSO
# profile, environment credentials, or an instance role. The accounts do not need to share
# an Organization, Control Tower, or SSO; only the trust into the central account that the
# bootstrapper sets up.

[profile xacc-central]
role_arn = ${XACC_CENTRAL_ROLE_ARN:?not set}
source_profile = $source_profile
region = $region
EOF

  local acct
  for acct in "${MANAGED_ACCOUNTS[@]:?not set}"; do
    printf '\n[profile xacc-%s]\nrole_arn = arn:aws:iam::%s:role/%s\nsource_profile = xacc-central\nregion = %s\n' \
      "$acct" "$acct" "${XACC_CHILD_ROLE_NAME:-devops-cross-account-admin-child-role}" "$region"
  done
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

  local target_account_id_to_test central_role_arn child_role_arn region
  target_account_id_to_test=${1:-}
  if [[ -z "$target_account_id_to_test" ]]; then
    LogError "${FUNCNAME[0]} requires the id of the account to test. Did you forget --test ACCOUNTID?"
    return 1
  fi

  # construct the arns based on the information we know (we can do this because
  # we always name the role the same in each child account, so the only differece is the account IDs)
  central_role_arn=${XACC_CENTRAL_ROLE_ARN:?not set}
  child_role_arn="arn:aws:iam::${target_account_id_to_test}:role/${XACC_CHILD_ROLE_NAME:?not set}"
  region="${AWS_REGION:-${AWS_DEFAULT_REGION:-ap-southeast-2}}"

  # check if we have credentials and that they're valid (doesn't check permissions)
  if [[ -z $PARAM_NO_VERIFY ]]; then
    LogVerbose "Checking AWS credentials..."
    if ! id=$(CheckAWSAuth); then
      LogError "AWS credentials missing or invalid (possibly expired)."
      return 2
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
        local -a command=(aws ec2 describe-instances --region "$region")
        local json
        LogInfo "Running '${command[*]}' to test child role configuration..."
        if json=$("${command[@]}"); then
          LogVerb "$(echo "$json" | jq '.Reservations | length') reservations found"
          LogInfo "Successfully ran command as child role $child_role_arn"
        else
          LogWarn "Successfully assumed child role but failed to run command '${command[*]}' as role $child_role_arn. This may not be fatal - check your setup."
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
# Loops through the list of managed accounts and runs TestSetup on each one
# Returns 0 if every account passed, 1 if any failed, 2 if not authenticated to the central account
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
  local id child_account_id result failures=0
  if id=$(CheckAWSAuth); then
    if [[ "$id" != "${XACC_CENTRAL_ACCOUNT_ID:?Please set this variable at the top of your script.}" ]]; then
      LogError "Current credentials are for account: '$id'. Please authenticate with central account ($XACC_CENTRAL_ACCOUNT_ID) creds for this test."
      return 2
    else
      LogVerb "Success - current authenticated account ($id) matches central account ID ($XACC_CENTRAL_ACCOUNT_ID)"
      # loop through each managed account
      local i=0
      for child_account_id in "${MANAGED_ACCOUNTS[@]:?notset}"; do
        LogDebug "Start processing on $child_account_id"
        # TestSetup runs in a subshell so that it doesn't override the assumed central role in this shell
        if result=$(2>&1 ENV_LOGLEVEL=warn TestSetup "$child_account_id"); then
          LogInfo "$child_account_id Passed"
        else
          LogError "$child_account_id Failed"
          (( ++failures ))
        fi
        LogVerbose "result messages (if any): '$result'"

        (( ++i ))
        # exit loop if we've reached the required depth
        if [[ $batch_depth -gt 0 ]]; then
          if [[ $i -ge $batch_depth ]]; then
            LogVerbose "Have reached the loop limit ($batch_depth) passed to us on the commandline. Breaking from the loop"
            break
          fi
        fi
      done
      LogInfo "$i tested, $failures failed."
      [[ $failures -eq 0 ]] || return 1
    fi
  else
    LogError "AWS credentials missing or invalid (maybe expired)"
    return 2
  fi
}
