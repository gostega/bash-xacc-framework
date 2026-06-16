# AWS Cross Account Administration Framework

A framework for performing commands or configuration changes in bulk across multiple AWS accounts.

Some more info, mostly diagrams: https://your-org.atlassian.net/wiki/your-docs-page

There are two main parts to this repository.

1. The **bootstrapper** - this sets up the framework of roles & policies configuration in a set of AWS accounts.
   - Only needs to be run once during initial setup (against a central account and against each child account)
   - Needs to be run each time a new account is added. See [###adding-new-accounts-later]
2. The **library** - a few functions for copying for use in your own repo / script, for actually using the framework.
   - copy `xacc_library.sh` into your project, and `source` it. You'll then have the functions available to you.
   - Note: the xacc library includes a full set of logging and debugging library functions which you can also use.

TODO:

- [ ] separate versioning for the bootstrap script vs the xacc library.

# Usage (of the actual library)

### Intentions

| **Intended Users**    | DevOps/Platform Staff / AWS Administrators       |
| --------------------- | ------------------------------------------------ |
| **Intended Use Case** | Run aws cli command across multiple aws accounts |

## Pre-requisites

1. The [bootstrapping](#bootstrapping) must have been done. Bootstrapping is a one time operation.
2. New AWS accounts must be bootstrapped when they are first created. See `bootstrap.sh --help` for details.

## First Steps

1. Look at the `--help` flag which should print out a lot of useful info.
2. Optionally, inspect the example in the ./demo folder. Or go look at the aws-ec2-inventory project, which actually utilises the xacc framework.
   - Note: the aws-ec2-inventory project is a little complex, since it is actually creating its own 'framework' as well which it will then use to query multiple aws accounts. So it can be a little confusing.
   - Normally, an admin might use the xacc library to do simpler one off tasks, for example a loop that loops through a few accounts and deletes all unassigned elastic IPs. Or something.
3. Copy the `xacc_library.sh` file to your project and dot source it (`source` or `.`) into your script.
   1. For a very robust example of how to do this, see how the bootstrap.sh does it. The example import block will be included at the bottom of this README as well, for reference.
4.

# Bootstrapping

Before the xacc framework can be used, it has to be configured on all accounts. This is what the boostrapping is for.

Run `bash bootstrap.sh --help` for detailed usage information and examples.

High level steps:

1. Copy `./in/bootstrap.env.example` to `./in/bootstrap.env` and set your values
2. Copy `./in/bootstrap_accounts.env.example` to `./in/bootstrap_accounts.env` and fill out your child accounts (for new accounts created later, simply add them in here and re-run)
3. Create `./credentials/central_account.env` and paste your SSO creds from your SSO provider in there, for your chosen central account (e.g. your ControlTower/central account)
4. Run `bash bootstrap.sh --init`. See code comments and `--help` for detail on what that does
5. Paste SSO creds for the first child account into the console
6. Run `bash bootstrap.sh --create-child-role`
7. Repeat steps 5 and 6 for each account.

> Actually, there is a diagram which explains this. And a [confluence page](https://your-org.atlassian.net/wiki/your-docs-page).

## Adding new accounts later

1. Attach the policy to the central role using `bash bootstrap.sh --init --target $CHILDACCOUNTID`
2. Create the child role bash bootstrap.sh `--create-child-role` (Note: `--create-child-role` takes no arguments because it will just act in whichever account is currently authenticated, unless the current account is the central account)

## Removing deleted accounts

1. Comment out or delete the account ID from `./in/accounts_xacc.env`
2. Run through the full `--init` process (`bash bootstrap.sh --init`). This will remove the policies from the central role.

# Development

## Testing

Run `bash run-tests.sh` (currently only one test, testing the compiler)

## Compiling

Run `bash compiler.sh` which compiles the log & debug libraries, the generic helper functions, and the 'roles helper functions' into one script which is what users of the library will copy and import into their projects.

The name of the compiled script is currently `xacc_library.sh` but the name can be set in `compile.env`.

After making any changes, be sure to re-compile and commit the latest file to version control.

# References

## Robust 'import' (dotsource) example

```bash
#####################################################
#                 I M P O R T S                     #
#####################################################
# Used for sourcing other scripts
SCRIPT_PATH=$(dirname "${BASH_SOURCE[0]}")
UTIL_PATH="./util"
source packagelock || { [[ [[ "${ENV_STRICT^^}" == "TRUE" ]] && { 1>&2 echo "$0: Failed to source packagelock" && exit 1; } || true; } # optional. see below for example packagelock contents.

# Import helper functions
function_to_import="XXX" # replace this with the name of one of the functions inside the library or script you're importing
if ! [[ $(type -t "$function_to_import") == function ]]; then
  LogVerbose "helper functions not detected. Attempting to import.."
  helperpath="${SCRIPT_PATH:?please set SCRIPT_PATH!}"/${UTIL_PATH}/helper_functions.sh
  if [[ -f $helperpath ]]; then
      LogVerbose "$helperpath file found. Importing..."
      # shellcheck source=$helperpath disable=SC1091
      source "$helperpath"
      # Check that the function we wanted to test is now available
      if ! [[ $(type -t "$function_to_import") == function ]]; then
        if [[ "${ENV_STRICT^^}" == "TRUE" ]]; then
          LogError "dot source of $helperpath succeeded, but expected function $function_to_import is still not available :("
          exit 1
        else
          LogWarn "dot source of $helperpath succeeded, but expected function $function_to_import is still not available :("
          LogWarn "we will continue anyway, without helper functions. To throw an error instead of continuing, use 'ENV_STRICT=true'"
        fi
      else
        LogVerbose "Import of $helperpath successful"
      fi
  else
      LogWarn "failed to source helper functions - $helperpath not present or not accessible"
      # exit if we failed to load the helper functions
      # ${var^^} notation changes variable value to uppercase
      { [[ "${ENV_STRICT^^}" == "TRUE" ]] && exit 5; } || LogInfo "we will continue anyway, without helper functions. To throw an error instead of continuing, use 'ENV_STRICT=true'"
  fi
fi
```

Example `packagelock` contents:

```bash
##
# This file gets dot sourced by main.sh, compile.env and deploy.sh
##

# The name & version of the project. Used by both compile.sh and deploy.sh
PROJECT_NAME="xacc_library"

# versions of any libraries we import.
DEBUG_LIB_VERSION=3.2.0 # the version of the debug library we're using.
LOG_LIB_VERSION=3.10.1 # the version of the logging library we're using.

# versions of tools we use
TEST_FRAMEWORK_VERSION=2.2.0 # the version of the test framework. Doesn't affect operation of the main program but putting it here helps with visibility
COMPILER_VERSION=2.8.0 # the version of the compiler tool. This variable is not referenced yet but may be in the future if I develop a package manager.
```

## Example Outputs

### Situation: Issue with your personal credentials

- You haven't pasted your credentials into your shell
- You did paste them, but they're expired
- Some other credentials exist in the environment that you've forgotten about or didn't notice, and these are invalid or expired

> These examples clearly demonstrate the difference between using the Wrapper method and the Manual method.
>
> With the manual method, we have more control and quit immediately after the first auth failure.
>
> With the wrapper method, the script continues to loop through everything despite having no valid credentials, and all the operations fail. This could be resolved by standardising some error codes returned by the various functions, and writing cases in our main calling function to handle these to account for different situations.

Manual:

```log
$ ENV_LOGLEVEL=warn bash example/demo.sh --manual
./example/demo.sh:1730 | 2023-06-21_10:28:35 | WARN | CheckAWSAuth: AUTH FAILURE: aws sts get-caller-identity response will be on next line:
An error occurred (ExpiredToken) when calling the GetCallerIdentity operation: The security token included in the request is expired
./example/demo.sh:1926 | 2023-06-21_10:28:35 | ERR! | AssumeXACCAdmin: AWS credentials missing or invalid (maybe expired). Expected current valid credentials for the XACC Central Account (111111111111).
./example/demo.sh:175 | 2023-06-21_10:28:35 | ERR! | ManualMethod: Failed to assume the cross account admin central role. Cannot proceed.
```

Wrapper:

```log
$ ENV_LOGLEVEL=warn bash example/demo.sh --wrapper
./example/demo.sh:1730 | 2023-06-21_10:20:43 | WARN | CheckAWSAuth: AUTH FAILURE: aws sts get-caller-identity response will be on next line:
An error occurred (ExpiredToken) when calling the GetCallerIdentity operation: The security token included in the request is expired
./example/demo.sh:1926 | 2023-06-21_10:20:43 | ERR! | AssumeXACCAdmin: AWS credentials missing or invalid (maybe expired). Expected current valid credentials for the XACC Central Account (111111111111).
./example/demo.sh:1259 | 2023-06-21_10:20:43 | ERR! | XACC: Failed to assume the cross account admin central role. Cannot proceed.
./example/demo.sh:224 | 2023-06-21_10:20:43 | ERR! | WrapperMethod: Failed to run aws s3 ls in 123456789123. Return code: '1'. stdout, if any: ''
./example/demo.sh:1730 | 2023-06-21_10:20:44 | WARN | CheckAWSAuth: AUTH FAILURE: aws sts get-caller-identity response will be on next line:
An error occurred (ExpiredToken) when calling the GetCallerIdentity operation: The security token included in the request is expired
./example/demo.sh:1926 | 2023-06-21_10:20:44 | ERR! | AssumeXACCAdmin: AWS credentials missing or invalid (maybe expired). Expected current valid credentials for the XACC Central Account (111111111111).
./example/demo.sh:1259 | 2023-06-21_10:20:44 | ERR! | XACC: Failed to assume the cross account admin central role. Cannot proceed.
./example/demo.sh:224 | 2023-06-21_10:20:44 | ERR! | WrapperMethod: Failed to run aws s3 ls in 333333333333. Return code: '1'. stdout, if any: ''
```

### Situation: valid auth, but issue with privileges

Why this happens:

- You pasted your credentials in the shell, but they're for the wrong account (not the central ControlTower account)
- Your account doesn't have have permission to assume the central admin role
  - Solution: add your arn in the `./in/bootstrap.env` file
  - Run `bash bootstrap.sh --init --limit 1` (the limit is because we don't need to run through all the child account stuff)
- The central role has been deleted.

What it looks like:

```bash
$ ENV_LOGLEVEL=warn bash example/demo.sh --manual
333333333333

An error occurred (AccessDenied) when calling the AssumeRole operation: User: arn:aws:sts::333333333333:assumed-role/AWSReservedSSO_AWSAdministratorAccess_EXAMPLE/first.user@example.com is not authorized to perform: sts:AssumeRole on resource: arn:aws:iam::111111111111:role/devops-cross-account-admin-central-role
./example/demo.sh:175 | 2023-06-21_10:33:50 | ERR! | ManualMethod: Failed to assume the cross account admin central role. Cannot proceed.
```
