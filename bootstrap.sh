#!/bin/bash
# shellcheck disable=SC1090
# SC1090 disable shellcheck warning about not following source files

##
# Objective
#   Sets up the framework for managing cross account CLI admin access in AWS.
#
# Assumptions
#   - You already have multiple other accounts and admin access to those accounts
#   - You want to set up a way of programmatically assuming admin roles in
#     those accounts, to perform bulk actions across multiple accounts, without
#     needing to copy paste credentials or open the browser to complete an SSO
#     challenge multiple times.
#
# Actions
#   1. Creates a role in a central account
#   2. Adds a Trust policy to the account, with the username(s) you've specified
#   3. Adds an inline permissions policy to that account, for the account(s) you've specified.
#   4. Creates a role in each managed account (this function must be called manually)
#
# Usage
#   1. Check and update the variables in this script (CENTRAL_ACCOUNT_ID, ADMIN_USERNAMES, MANAGED_ACCOUNTS)
#   2. Get credentials from your SSO provider and paste them into your terminal or aws credentials file (as [default])
#   3. Run the script.
#   4. Check the central role in the central account to see if everything applied as expected
#   5. Check one or two of the managed accounts to see if you can assume the roles in those accounts and the roles have the correct permissions
#
# Prerequisites
#   - jq installed
#   - awscli installed
#   - roles_helper_functions.sh present in current folder
##

# standard script header
set -o pipefail

# run from the script's own directory so all ./in, ./util, ./out paths resolve
# regardless of the caller's current working directory
cd "$(dirname "${BASH_SOURCE[0]}")" || { 1>&2 echo "$0: cannot cd to script dir"; exit 1; }

##
# Help text. Defined first so that --help and --version work before any config exists.
##
__usage_xacc_bootstrap="
NAME
    Bootstrap AWS Cross Account Setup

SYNOPSIS
    This script bootstraps the cross account admin setup. See script comments for additional details.
    It's recommended to run once first with --dry-run to check everything is as expected.
    All commands are designed for idempotency (it doesn't hurt to run them multiple times).
    Note: this is 'functional' idempotency (running it again won't break anything or throw an error)
    rather than 'touch' idempotency (running it again doesn't make any changes).

    These require pre-authentication with admin privs in the central account (or provide central account creds in ./credentials/central_account.env):
      bash $0 --init [--limit <X>]
      bash $0 --test-all [--limit <X>]
      bash $0 --test <ACCOUNTID>
      bash $0 --attach-central-perms-policy <CHILDACCOUNTID>
      bash $0 --delete-central-role
    These require pre-authentication with admin privs in the relevant child account:
      bash $0 --create-child-role
      bash $0 --delete-child-role
    These need no credentials:
      bash $0 --gen-aws-config [source-profile]
      bash $0 --help | --version

OPTIONS
    --init|--create-central-role
        Creates the central role. This command only needs to be run once.
        1. Checks if central role exists
        2. Creates if not (includes adding Trust policy)
        3. Generates and attaches permissions policy for each child account
        Supplemented by --limit and --target-child-account

    --create-child-role
        Create a child account role which trusts the central role and gives full admin in the child account
        Must be run once for each child account.
        Requires pre-existing authentication. Usually, this is done by copy-pasting the SSO
        credentials into the environment prior to running this command.

        ACTIONS:
          Checks if child role exists.
          If yes:
            - tests the child role, if ./credentials/central_account.env exists and size is > 0
          If not:
          - Generates permissions policy for full admin rights
          - Generates a trust policy for the central account ARN (which is a constant)
        1.1 replace trust policy https://docs.aws.amazon.com/cli/latest/reference/iam/update-assume-role-policy.html
        2.2. Create child role if not exist, trusting central arn, save resulting child arn

    --test <ACCOUNTID>
        Assume the central role, then the child role in ACCOUNTID, and run a read-only command there.
        (--test --target-child-account <ACCOUNTID> also works.)

    --test-all
        --test for every managed account (honours --limit). Exits non-zero if any account fails.

    --attach-central-perms-policy <CHILDACCOUNTID>
        Attach the policy allowing the central role to assume the child role in CHILDACCOUNTID.
        Usually done for you by --init.

    --delete-central-role
        Attempts to delete the role with name '${XACC_CENTRAL_ROLE_NAME:-devops-cross-account-admin-central-role}' in the currently authenticated account.
        Obviously, to work properly this requires pre-auth into the central account, with appropriate privileges.
        Note: the AWS CLI for deleting roles takes the role name as an argument, not the ARN.

    --delete-child-role
        Deletes the the role with name '${XACC_CHILD_ROLE_NAME:-devops-cross-account-admin-child-role}' in the currently authenticated account.
        Obviously, to work properly this requires pre-auth into the child account, with appropriate privileges.
        Note: the AWS CLI for deleting roles takes the role name as an argument, not the ARN.

    [--limit|--batch-depth|--loop-depth]
        Stop processing after the first X accounts. E.g. --limit 1 will process 1 child account then stop.
        This flag supplements --init and --test-all
        When running --init, the limit is on the policies attached to the central account.

    [--dryrun|--dry-run]
        Preview actions without actually doing them.
        Supports
          --init

    [--target-child-account]
        Only process for a specific child account. Most commonly used with --init, when adding a new AWS account,
        to avoid cycling through the entire list of accounts.
        May ignore --limit in the future, for now it just takes precedence.

    [--gen-aws-config [source-profile]]
        Print ~/.aws/config profile blocks for the whole xacc role chain to stdout, one
        'xacc-<accountid>' profile per managed account. The aws cli then chains the
        central -> child assumption natively, so you can run
        'aws --profile xacc-<accountid> <command>' without re-pasting credentials.
        The source-profile (DEFAULT: xacc-central-base) is the profile that authenticates
        you to the central account; you define it yourself however you authenticate (IAM
        access keys, an SSO profile, environment credentials, an instance role). This does
        not require the accounts to share an Organization, Control Tower, or SSO.
        If you're happy with the output, append to your aws config:   bash $0 --gen-aws-config >> ~/.aws/config

    --version
        Print the current version.

EXIT CODES
    0 on success. Non-zero if the action failed - including --test-all when any account fails.

## Environment variables inherited from imported libraries (bash_log_library and bash_debug_library)

  ENV_LOGLEVEL      [Default: 'error']      The level of logging to printout to the screen. Options [DEBUG|VERBOSE|INFO|WARN|ERROR]

  ENV_LOGMODE       [Default: 'FULL']       The style in which to print logs. Options [FULL(*default)|MODERATE|MINIMAL|RAW]

  ENV_DEBUGMODE     [Default: 'SIMPLE']     The style in which to print debug info. Options [ALL|HIGH|DETAIL(*default)|SIMPLE|LITE]

  ENV_DEBUGLEVEL    [Default: 'debug1']     The depth of debug (verbosity) to printout. Options [debug1|debug2|debug3|debug4|debug5|debug6]
                                            Use higher levels to get more info such as notification of leaving a function.
                                            Levels 4-6 are extremely verbose and usually reserved for debugging the debug library itself.


EXAMPLES
  $ bash $0 --delete-child-role
  .$0:276 | 2022-12-22_13:06:52 | INFO | DeleteChildRole: Role 'devops-cross-account-admin-child-role' doesn't exist in account 111111111111. Nothing to delete.

For more detail see the README in the project repository.

Report bugs or request improvements:    https://github.com/gostega/bash-xacc-framework/issues
Script home page:                       https://github.com/gostega/bash-xacc-framework
"


# --help and --version need no config or credentials, so answer them before loading either
for arg in "$@"; do
  case "$arg" in
    -h|--help) 1>&2 echo "$__usage_xacc_bootstrap"; exit 0 ;;
    --version) cat ./version; exit 0 ;;
  esac
done

# output directories
results_outdir="./out/results/"
json_outdir="./out/json_policies"
test -d "$results_outdir" || mkdir -p "$results_outdir"
test -d "$json_outdir" || mkdir -p "$json_outdir"

# Set default log modes
export ENV_LOGLEVEL=${ENV_LOGLEVEL:-"info"}
# export ENV_DEBUGMODE=${ENV_DEBUGMODE:-"lite"}
# export ENV_DEBUGLEVEL=${ENV_DEBUGLEVEL:-"debug3"}

# Source the bootstrap values
BOOTSTRAP_FILE="./in/bootstrap.env"
source "$BOOTSTRAP_FILE" || { echo "error sourcing $BOOTSTRAP_FILE, check file exists."; exit 7; }

# the account in which the central role will reside
# This value is obtained from the ./in/bootstrap.env file.
#CENTRAL_ACCOUNT_ID=

# output of processed accounts
CHILD_ARN_LIST_FILE="./child_arns.csv"

# A list of all AWS accounts which will be managed by this scheme.
# The central ControlTower account has been deliberately excluded from this list
# because it is the central account in the scheme.
ACCOUNTS_FILE="./in/bootstrap_accounts.env"
source "$ACCOUNTS_FILE" || { echo "error sourcing $ACCOUNTS_FILE, check file exists."; exit 8; }
declare -a MANAGED_ACCOUNTS
[[ ${#MANAGED_ACCOUNTS_XACC_DOTENV[@]} -gt 0 ]] || { echo "MANAGED_ACCOUNTS_XACC_DOTENV is empty or not set in $ACCOUNTS_FILE"; exit 8; }
MANAGED_ACCOUNTS=("${MANAGED_ACCOUNTS_XACC_DOTENV[@]}")

# One name for the child role. bootstrap.env calls it CHILD_ROLE_NAME and the library calls it
# XACC_CHILD_ROLE_NAME; whichever is set wins, and both end up the same.
XACC_CHILD_ROLE_NAME="${XACC_CHILD_ROLE_NAME:-${CHILD_ROLE_NAME:-devops-cross-account-admin-child-role}}"
CHILD_ROLE_NAME="$XACC_CHILD_ROLE_NAME"
export XACC_CHILD_ROLE_NAME

#####################################################
#                 I M P O R T S                     #
#####################################################
# Used for sourcing other scripts
SCRIPT_PATH=$(dirname "${BASH_SOURCE[0]}")
UTIL_PATH="./util"
source packagelock

# Import log library, if function not already present (e.g. if we're a compiled file)
loglibpath="${SCRIPT_PATH:?please set SCRIPT_PATH!}"/${UTIL_PATH}/bash_log_library_${LOG_LIB_VERSION}.sh
if ! [[ $(type -t "LogInfo") == function ]]; then
    [[ ${ENV_LOGLEVEL^^} =~ VERBOSE|DEBUG ]] && 1>&2 echo "${BASH_SOURCE[0]}: importing log library..."
    if [[ -f $loglibpath ]]; then
        # shellcheck source=$loglibpath disable=SC1091
        source "$loglibpath"
    else
        1>&2 echo "${BASH_SOURCE[0]}: failed to source logging library - $loglibpath not present or not accessible"
        # exit if we failed to load the log library
        # ${var^^} notation changes variable value to uppercase
        [[ "${ENV_STRICT^^}" == "TRUE" ]] && exit 3 || 1>&2 echo "${BASH_SOURCE[0]}: we will continue anyway, without logging. To throw an error instead of continuing, use 'ENV_STRICT=true'"
    fi
fi

# Import core functions if not present
LogVerbose "Checking if essential functions are present..."
function_to_import="AssumeRole"
if ! [[ $(type -t "$function_to_import") == function ]]; then
  LogVerbose "$function_to_import function not detected. Attempting to import.."
  importpath="./${UTIL_PATH}/roles_helper_functions.sh"
  if [[ -f "${importpath:?notset}" ]]; then
      LogVerbose "$importpath file found. Importing..."
      # shellcheck source=$funcpath disable=SC1091
      source "$importpath"
      # Check that the function we wanted to test is now available
      if ! [[ $(type -t "$function_to_import") == function ]]; then
        LogError "dot source of $importpath succeded, but expected function $function_to_import is still not available :("
        exit 1
      else
        LogVerbose "Import of $importpath successful"
      fi
  else
      LogError "failed to source script - $importpath not present or not accessible"
      # exit if we failed to load the functions
      exit 4
  fi
  # clear variables in case we're copying pasting below
  unset importpath
fi

# Import helper functions
function_to_import="DryRun"
if ! [[ $(type -t "$function_to_import") == function ]]; then
  LogVerbose "helper functions not detected. Attempting to import.."
  importpath="${SCRIPT_PATH:?please set SCRIPT_PATH!}"/${UTIL_PATH}/helper_functions.sh
  if [[ -f "${importpath:?notset}" ]]; then
      LogVerbose "$importpath file found. Importing..."
      # shellcheck source=$helperpath disable=SC1091
      source "$importpath"
      # Check that the function we wanted to test is now available
      if ! [[ $(type -t "$function_to_import") == function ]]; then
        if [[ "${ENV_STRICT^^}" == "TRUE" ]]; then
          LogError "dot source of $importpath succeeded, but expected function $function_to_import is still not available :("
          exit 1
        else
          LogWarn "dot source of $importpath succeeded, but expected function $function_to_import is still not available :("
          LogWarn "we will continue anyway, without helper functions. To throw an error instead of continuing, use 'ENV_STRICT=true'"
        fi
      else
        LogVerbose "Import of $importpath successful"
      fi
  else
      LogWarn "failed to source helper functions - $importpath not present or not accessible"
      # exit if we failed to load the helper functions
      # ${var^^} notation changes variable value to uppercase
      { [[ "${ENV_STRICT^^}" == "TRUE" ]] && exit 5; } || LogInfo "we will continue anyway, without helper functions. To throw an error instead of continuing, use 'ENV_STRICT=true'"
  fi
fi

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

###################################################
#    F U N C T I O N S
###################################################

##
# Delete the role name provided as argument
# https://awscli.amazonaws.com/v2/documentation/api/latest/reference/iam/delete-role.html
##
DeleteRole () {
  [[ $(type -t "BashDebug") == function ]] && BashDebug "$*" # standard debug header for all functions

  local rolename policyname
  rolename=${1:?"${FUNCNAME[0]} requires the name of the role to delete on \$1!"}
  shift
  # $2 onwards: the role's inline policies, all of which have to go before the role can

  # delete policies from the role first
  # https://awscli.amazonaws.com/v2/documentation/api/latest/reference/iam/delete-role-policy.html
  local policies_deleted="true"
  for policyname in "$@"; do
    DryRun "aws iam delete-role-policy --role-name ${rolename} --policy-name ${policyname}" || policies_deleted="false"
  done

  if [[ "$policies_deleted" == "true" ]]; then
    # policies deleted ok

    # delete the role
    local delete_role_command
    delete_role_command="aws iam delete-role --role-name ${rolename}"
    if DryRun "$delete_role_command"; then
      LogInfo "Successfully deleted role '$rolename'"
    else
      err=$?
      LogError "Failed to delete role '$rolename'. aws command probably printed out some relevant info"
      return $err
    fi
  else
    # failed to delete policies
    LogError "Failed to delete the policies off the role $rolename. Couldn't delete the role."
    return 1
  fi
}

##
# Delete a child role.
# Takes no arguments because the aws iam delete role command only takes a role name
# and the role name is the same in every child account. So it will delete the role name
# of whatever account we're currently authed in
# shellcheck disable=SC2120
DeleteChildRole () {
  [[ $(type -t "BashDebug") == function ]] && BashDebug "$*" # standard debug header for all functions

  # Check if the role exists first
  if CheckRoleExists "$CHILD_ROLE_NAME" >/dev/null; then

    # get the inline policies on the role, one array member each
    local -a list_of_policies
    mapfile -t list_of_policies < <(aws iam list-role-policies --role-name "$CHILD_ROLE_NAME" | jq -r '.PolicyNames[]')
    LogVerb "List of policies: ${list_of_policies[*]}"

    # pass role name to the DeleteRole function to do the actual deletion
    DeleteRole "$CHILD_ROLE_NAME" "${list_of_policies[@]}"
  else
    LogInfo "Role '$CHILD_ROLE_NAME' doesn't exist in account $(CheckAWSAuth). Nothing to delete."
  fi
}

##
# Delete the central role
# Takes no arguments because the aws iam delete role command only takes a role name
# and the role name is constant for the central account.
# shellcheck disable=SC2120
DeleteCentralRole () {
  [[ $(type -t "BashDebug") == function ]] && BashDebug "$*" # standard debug header for all functions

  # Check if the role exists first
  if CheckRoleExists "$XACC_CENTRAL_ROLE_NAME" >/dev/null; then

    # get the inline policies on the role (one per managed account), one array member each
    local -a list_of_policies
    mapfile -t list_of_policies < <(aws iam list-role-policies --role-name "$XACC_CENTRAL_ROLE_NAME" | jq -r '.PolicyNames[]')
    LogVerb "List of policies: ${list_of_policies[*]}"
    # pass role name to the DeleteRole function to do the actual deletion
    DeleteRole "$XACC_CENTRAL_ROLE_NAME" "${list_of_policies[@]}"
  else
    LogInfo "Role '$XACC_CENTRAL_ROLE_NAME' doesn't exist in account $(CheckAWSAuth). Nothing to delete."
  fi
}

# Central account (one time creation)
# We'll come back to the central account later after retreiving the arn for each of the child account roles
CreateCentralRole () {
  [[ $(type -t "BashDebug") == function ]] && BashDebug "$*" # standard debug header for all functions

  local arn
  if arn=$(CheckRoleExists "$XACC_CENTRAL_ROLE_NAME"); then
    LogInfo "$XACC_CENTRAL_ROLE_NAME already exists."
    LogVerb "Returning $arn on stdout"
    echo "$arn"
  else
    current_account_id=${GLOBAL_CURRENTLY_AUTHENTICATED_ACCOUNT_ID:-$(aws sts get-caller-identity | jq .Account -r)}
    LogWarn "Current authenticated account ID is $current_account_id, please check that is correct."

    #-TRUST-#
    policy_trust_these_staff=$(GetTrustPolicyJSON_AllowAssumeRole_OneOrMoreArns "${ADMIN_USER_ARNS[@]}")

    if central_role_arn=$(CreateRole --role-name "$XACC_CENTRAL_ROLE_NAME" --trust-policy-name "$BOOTSTRAP_CENTRAL_TRUST_POLICY_NAME" --trust-policy-json "$policy_trust_these_staff"); then
      export central_role_arn # export it in case we're sourcing the script instead of calling it from a parent script. Ideally, we'll be calling the functions from a parent
      echo "$central_role_arn"
    else
      return $?
    fi
  fi
}

##
# Attaches a policy to the central role
# Usually meant to be called by AttachPoliciesToCentralRole which loops through all accounts
##
AttachPolicyToCentralRole () {
  [[ $(type -t "BashDebug") == function ]] && BashDebug "$*" # standard debug header for all functions

  local arn id
  id="${1:?Please provide the id of the child account as \$1}" || return 7
  arn="arn:aws:iam::${id}:role/${CHILD_ROLE_NAME}"

  # construct the policy name
  perms_policy_name="${BOOTSTRAP_CENTRAL_PERMS_POLICY_PREFIX}_${id}"

  # generate the policy json. This policy is attached to the CENTRAL ROLE and gives 'AllowAssume' with resource 'CHILD ARN'
  policy_assume_child_role_json=$(GetPermsPolicyJSON_AllowAssumeRole_SpecificARN "$arn") || { LogError "Err: '$?'. failed to generate policy"; return 8; }

  ##
  # Stage the permissions policy file
  ##
  local perms_policy_output_file
  perms_policy_output_dir="./out/json_policies"
  mkdir -p "$perms_policy_output_dir"
  perms_policy_output_file="${perms_policy_output_dir}/perms_policy_${perms_policy_name:?"Please provide a perms policy name"}_${id}.json"
  # output the policy json to file to supply to --policy-document later
  if ! OutputToJson "$policy_assume_child_role_json" "$perms_policy_output_file"; then
    err="$?"
    LogWarn "Some issue with outputting to json. Returning error code of $err"
    return $err
  fi

  ##
  # Apply the policy to the role
  ##
  # generate the command
  command="aws iam put-role-policy --role-name $XACC_CENTRAL_ROLE_NAME --policy-name $perms_policy_name --policy-document file://$perms_policy_output_file"
  # run the command (using the DryRun helper function if present)
  if DryRun "$command"; then
    LogInfo "Successfully attached policy $perms_policy_name to $XACC_CENTRAL_ROLE_NAME"
  else
    LogError "There was an issue attaching the policy."
    return 10
  fi

}

##
# Loops through the list of managed accounts and attaches a policy
# to the central role for each one.
##
# shellcheck disable=SC2120
AttachPoliciesToCentralRole () {
  [[ $(type -t "BashDebug") == function ]] && BashDebug "$*" # standard debug header for all functions

  # setup loop counters (for when --limit is active)
  local i
  i=0
  # loop through accounts
  for child_account_id in "${MANAGED_ACCOUNTS[@]}"; do
    LogVerb "processing $child_account_id"
    # check if the current account matches the desired target
    # to avoid skipping all accounts when --target isn't active, we set PARAM_CHILD_ACCOUNT_ID (if it's blank) to the currently active child account
    if [[ "${child_account_id}" == "${PARAM_CHILD_ACCOUNT_ID:-$child_account_id}" ]]; then
      AttachPolicyToCentralRole "$child_account_id"
      (( i++ ))

      # exit loop if we've reached the required depth
      if [[ $PARAM_BATCH_DEPTH -gt 0 ]]; then
        if [[ $i -ge $PARAM_BATCH_DEPTH ]]; then
          LogInfo "Have reached the loop limit ($PARAM_BATCH_DEPTH) passed to us on the commandline. Breaking from the loop"
          break
        fi
      fi
    else
      LogVerb "skipping $child_account_id as it doesn't match $PARAM_CHILD_ACCOUNT_ID specified by --target|--target-child-account"
    fi
  done
}

##
# Create a child account role which trusts the central role and gives full admin in the child account
# Returns 0 if the role exists (and, when tested, passed), 1 if creating it failed,
# 2 if authenticated to the central account instead of a child, 3 for credential problems,
# 5 if the role exists but the follow-up test failed.
##
# shellcheck disable=SC2120
CreateChildRole () {
  [[ $(type -t "BashDebug") == function ]] && BashDebug "$*" # standard debug header for all functions

  local central_arn
  central_arn=${CENTRAL_ROLE_ASSUMED_ARN:?"${FUNCNAME[0]} requires the assumed arn of the central role!"}

  # make sure we aren't still in the central account
  local id
  if id=$(CheckAWSAuth); then
    # check if the currently authenticated ID matches what we expect
    if [[ "$id" == "$XACC_CENTRAL_ACCOUNT_ID" ]]; then
      LogVerb "We are authenticated with $id which matches CENTRAL_ACCOUNT_ID configured in $BOOTSTRAP_FILE"
      LogError "We were told to create a child role, but looks like we're in the central account ($id). Either authenticate with correct credentials, or correct the defined ID."
      return 2
    fi
  else
    LogError "Please provide valid AWS credentials"
    return 3
  fi

  ##
  # Credentials file location
  # Used to verify the child role after creation, by assuming it via the central role
  ##
  credfile="./credentials/central_account.env"

  # get current id
  local current_account_id
  current_account_id=$(aws sts get-caller-identity | jq .Account -r)

  # check if the role already exists
  if child_arn=$(CheckRoleExists "$CHILD_ROLE_NAME"); then
    LogInfo "Child role already exists."
    echo "$child_arn"
    do_test="true"
  else

    # Generate json
    policy_full_admin_json=$(GetPermsPolicyJSON_FullAdmin) || { LogError failed to generate permissions policy; return 1; }
    policy_trust_central_role=$(GetTrustPolicyJSON_AllowAssumeRole_OneOrMoreArns "$central_arn") || { LogError failed to generate trust policy; return 1; }

    # create the role
    if child_role_arn=$(CreateRole --role-name "$CHILD_ROLE_NAME" --perms-policy-name "$CHILD_PERMS_POLICY_NAME" --perms-policy-json "$policy_full_admin_json" --trust-policy-name "$CHILD_TRUST_POLICY_NAME" --trust-policy-json "$policy_trust_central_role"); then
      LogInfo "Successfully created child role in account '$current_account_id'."
      LogInfo "If central account creds are present at $credfile, we will test using --test"

      # "Logging accountid and arn to csv and here: '$current_account_id,$child_role_arn'."
      echo "$current_account_id,$child_role_arn" >> "$CHILD_ARN_LIST_FILE"

      do_test="true"
    else
      LogError "Issue creating child role"
      return 1
    fi
  fi

  LogInfo "Waiting for role to exist...(note: if this takes longer than 30 seconds, you may need to terminate the script)."
  local command_wait
  command_wait="aws iam wait role-exists --role-name $CHILD_ROLE_NAME"
  DryRun "$command_wait" && role_exists="true" # there is a reason I used role_exists=true rather than enclosing everything in an if statement. But can't remember right now.
  [[ "$role_exists" == "true" ]] && LogInfo "Success! Role exists. Giving AWS 10 seconds to really be ready, otherwise it fails sometimes..."
  sleep 10 # wait another 10 seconds because sometimes 'aws iam wait role-exists' seems to return before the role is really ready. 5 seconds isn't long enough either.
  LogVerb "10 sec sleep finished."

  # Test the role
  LogVerb "Checking if we are supposed to test the new role..."
  if [[ "$do_test" == "true" ]]; then
    LogInfo "Testing the new role"

    # source creds if exist (and not empty) and do test
    LogVerb "Checking if $credfile is present and not empty. If so, we'll attempt to use the credentials therein."
    if [[ -s $credfile ]]; then
      LogInfo "Using credentials that we found in $credfile to test the new role (tip: make sure they are not expired, or this will fail)."
      source $credfile

      # Check if the sourced credentials auth us for the right account (central account)
      local id
      if id=$(CheckAWSAuth); then
        # check if the currently authenticated ID matches what we expect
        if [[ "$id" == "$XACC_CENTRAL_ACCOUNT_ID" ]]; then
          # this is good
          LogInfo "We are authenticated with $id which matches CENTRAL_ACCOUNT_ID configured at top of this script."
          # wait for the role to be properly created before testing
          if [[ -n $role_exists ]]; then
            if TestSetup "$current_account_id"; then
              LogInfo "Test succeeded!"
            else
              LogWarn "Test failed! This may not be fatal but may be due to (usually) a race condition (too soon after role creation) or sometimes invalid credentials in $credfile"
              LogWarn "May also be because you're adding a new child AWS account and didn't first run 'bash bootstrap.sh --init --target $current_account_id'"
              LogWarn "If that's the case, remember to also add this new child account to $ACCOUNTS_FILE"
              return 5
            fi
          else
            # The supposedly recently created child role doesn't appear to exist yet
            LogWarn "aws wait for role exist failed. This may not necessarily indicate a problem with the setup. Check manually via the console."
          fi
        else
          LogWarn "The credentials in $credfile are for account $id, not the central account ($XACC_CENTRAL_ACCOUNT_ID). Not testing."
          return 3
        fi
      else
        LogError "To test the child role assumption, need valid Central Account AWS credentials, those in $credfile were invalid"
        return 3
      fi
    else
      LogVerb "\$credfile ('$credfile') missing or empty, not testing."
    fi
  fi
}


##############################################
#         M A I N
##############################################
##
# The main loop which controls the flow
#
# Main setup (--init):
##
Setup () {
  [[ $(type -t "BashDebug") == function ]] && BashDebug "$*" # standard debug header for all functions

  # source helper script
  # file="util/roles_helper_functions.sh"
  # [[ -f "$file" ]] && source "$file" || 1>&2 echo "$0: ERROR SOURCING $file"

  # check if we have aws creds available
  if ! id=$(CheckAWSAuth); then
    LogError "AWS credentials missing or invalid. Please fix this then try again."
    return 1
  else
    # since we can authenticate ok, proceed with the rest

    # check if the currently authenticated ID matches what we expect
    if [[ "$id" != "$XACC_CENTRAL_ACCOUNT_ID" ]]; then
      LogError "Currently authenticated ID doesn't match \$XACC_CENTRAL_ACCOUNT_ID configured at top of this script. Either authenticate with correct credentials, or correct the defined ID."
      return 2
    else
      # it does match, proceed to create the central role
      GLOBAL_CURRENTLY_AUTHENTICATED_ACCOUNT_ID=$id
      export GLOBAL_CURRENTLY_AUTHENTICATED_ACCOUNT_ID

      if central_role_arn=$(DryRun CreateCentralRole); then
        export central_role_arn
        # echo "$central_role_arn" # commenting this out as it doesn't appear to be needed.
        LogInfo "Created central role, will now attach policies."
        if DryRun AttachPoliciesToCentralRole; then
          LogInfo "Attached permissions policies for each account, ready to create child accounts."
          YELLOW='\033[1;33m'
          NC='\033[0m' # No Color
          LogInfo "Now run ${YELLOW}bash $0 --create-child-role${NC} in each account (auth to the account first)."
          LogInfo "For at least the first couple of accounts, it's recommended to auth back to the central account, then run --test <child-account-id> to make sure everything is working before doing all the rest."
        else
          LogWarn "Failed to attach policies to the central account."
        fi
        # LogInfo "Once that is done, re-auth to central account and run AttachPolicyToCentralRole for each entry in $CHILD_ARN_LIST_FILE"
      else
        LogError "Issue creating central role. Try again with ENV_LOGLEVEL=verbose or debug for more info."
        return 1
      fi
    fi
  fi
}


#############################################################
#   P A R S E   C O M M A N D L I N E   A R G U M E N T S   #
#############################################################
# NOTE: this is normally at the top, but has to be at the bottom
# in this script because it refers to functions which need to be
# above the line referencing them (Bash limitation)
# Credit: Drew Stokes [https://drewstokes.com/bash-argument-parsing]
# 'shift' keyword: # https://tldp.org/LDP/Bash-Beginners-Guide/html/sect_09_07.html
while (( "$#" )); do
  case "$1" in
    -h|--help|--version)
        # answered at the top of the script, before any config was loaded
        shift
        ;;
    # supplementary flag
    --dryrun|--dry-run)
        export ENV_DRYRUN=TRUE
        shift
        ;;
    # supplementary flag
    --limit|--batch-depth|--loop-depth)
        if [ -n "$2" ] && [ "${2:0:1}" != "-" ]; then
          PARAM_BATCH_DEPTH=$2
          shift 2
        else
          1>&2 echo "$0: Error: $1 needs a number of accounts. See --help for more details."
          exit 1
        fi
        ;;
    # action flag
    --init|--create-central-role)
        # call the setup function
        PARAM_INIT="TRUE"
        shift
        ;;
    # action flag
    --create-child-role)
        PARAM_CREATE_CHILD_ROLE="TRUE"
        shift
        ;;
    # action flag
    --delete-central-role)
        PARAM_DELETE_CENTRAL_ROLE="TRUE"
        shift
        ;;
    # action flag
    --delete-child-role)
        PARAM_DELETE_CHILD_ROLE="TRUE"
        shift
        ;;
    # action flag
    --attach-central-perms-policy)
        if [ -n "$2" ] && [ "${2:0:1}" != "-" ]; then
          # run after all flags are read, so that a --dry-run anywhere on the line applies
          PARAM_ATTACH_CENTRAL_PERMS_POLICY=$2
          shift 2
        else
          1>&2 echo "${FUNCNAME[0]:-$0}: Error: Argument for $1 is missing. See --help for usage information."
          exit 1
        fi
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
        # shellcheck disable=SC2034 # read by TestSetup, in the library
        PARAM_NO_VERIFY="TRUE"
        ENV_LOGLEVEL="info"
        PARAM_TESTALL="TRUE"
        shift
        ;;
    # supplementary flag
    --target|--target-child-account)
        if [ -n "$2" ] && [ "${2:0:1}" != "-" ]; then
          PARAM_CHILD_ACCOUNT_ID=$2
          shift 2
        else
          1>&2 echo "Error: Argument for $1 is missing. See --help for usage information."
          exit 1
        fi
        ;;
    # action flag
    --gen-aws-config)
        PARAM_GEN_AWS_CONFIG="TRUE"
        # optional source-profile argument
        if [ -n "$2" ] && [ "${2:0:1}" != "-" ]; then
          PARAM_GEN_AWS_CONFIG_SOURCE_PROFILE=$2
          shift 2
        else
          shift
        fi
        ;;
    --*=|-*) # unsupported flags
        1>&2 echo "Error: Unsupported flag $1"
        exit 1
        ;;
    *)
        1>&2 echo "Error: Unexpected argument $1. See --help for usage information."
        exit 1
        ;;
  esac
done

# The exit code is that of the last action that failed, so scripts and CI can tell
rc=0

# check for attach-central-perms-policy
if [[ -n $PARAM_ATTACH_CENTRAL_PERMS_POLICY ]]; then
  AttachPolicyToCentralRole "$PARAM_ATTACH_CENTRAL_PERMS_POLICY" || rc=$?
fi

# check for test param. The account id comes from --test ID or --target
if [[ -n $PARAM_TEST ]]; then
  TestSetup "$PARAM_CHILD_ACCOUNT_ID" || rc=$?
fi

# check for TestAll
if [[ -n $PARAM_TESTALL ]]; then
  TestAll "$PARAM_BATCH_DEPTH" || rc=$?
fi

# check for gen-aws-config (writes config to stdout, logs to stderr)
if [[ -n $PARAM_GEN_AWS_CONFIG ]]; then
  GenerateAwsConfig "$PARAM_GEN_AWS_CONFIG_SOURCE_PROFILE"
  exit $?
fi

# check for Init
if [[ -n $PARAM_INIT ]]; then
  Setup "" || rc=$? # calling it with empty arg to keep shellcheck quiet
fi

# check for create child role
if [[ -n $PARAM_CREATE_CHILD_ROLE ]]; then
  CreateChildRole
  exit $?
fi

# check for delete central role
if [[ -n $PARAM_DELETE_CENTRAL_ROLE ]]; then
  DeleteCentralRole
  exit $?
fi

# check for delete child role
if [[ -n $PARAM_DELETE_CHILD_ROLE ]]; then
  DeleteChildRole
  exit $?
fi

LogInfo "End of script."
exit $rc

# End of script
