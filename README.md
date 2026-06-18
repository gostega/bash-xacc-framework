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

> ## ⚠️ Note for auditors (human or AI)
>
> **This repository is a library, not an application.** Its functions are public
> API — they exist to be `source`d and called by *other* scripts, or copied in
> via the compiled `xacc_library.sh`. The actual callers live in **other repos**
> (e.g. the `aws-ec2-inventory` project), not here.
>
> Consequently:
>
> - **A function with no caller inside this repo is expected, not dead.** Absence
>   of an in-repo call site is *not* evidence a function is unused. Do not flag
>   library functions as dead code on that basis.
> - **The bundled logging and debugging libraries are intended deliverables**, not
>   accidental bloat. Consumers are meant to use them too (see point 2 above).
> - **`compiler.sh` is load-bearing, not dead toolchain.** It bundles the library
>   files into the single distributable `xacc_library.sh` (see [Compiling](#compiling)).
>   There is deliberately no `main.sh` — this is a library, so there's no entrypoint.
> - The exception: the **bootstrapper** (`bootstrap.sh`) *is* an application with a
>   `main` flow and CLI flags. Its internal helpers follow normal dead-code rules.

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

## Using ~/.aws/config to avoid re-pasting credentials

The steps above require pasting credentials into the console for the central account,
and again for each child account. Most of that pasting can be avoided, because the aws
cli can chain role assumption natively via `~/.aws/config` (using `role_arn` and
`source_profile`). That is the same central -> child assumption the `XACC` and `Assume*`
functions do by hand, so we can let the cli do it instead.

Importantly, this does not depend on the accounts sharing an AWS Organization, Control
Tower, or SSO. The framework is built for exactly the case where they don't - for
example an MSP managing client accounts that sit outside its own organisation. As long
as you have credentials for an account, the bootstrapper can add a trust into the
central account, and once that trust exists the cli can chain into it. How you obtain
the credentials for the central account is entirely up to you: IAM access keys in
`~/.aws/credentials`, an SSO profile, environment credentials, or an instance role all
work the same way here.

Note: this does not change anything about the roles, trust policies, or permissions
created by the bootstrapper. The setup in AWS is identical. Only the way credentials
are obtained on the client side changes, so the paste method continues to work as before.

First, define the profile that authenticates you to the central account. This is the
one part you write yourself, because it depends on how you authenticate. For accounts
you hold IAM keys for (the MSP / non-Control-Tower case), that is just a profile in
`~/.aws/credentials`:

```ini
[xacc-central-base]
aws_access_key_id = AKIA....
aws_secret_access_key = ....
```

If instead you are on AWS Identity Center (SSO), define an sso-backed profile with the
same name; the rest below is unchanged:

```ini
[sso-session myorg]
sso_start_url = https://myorg.awsapps.com/start
sso_region = ap-southeast-2
sso_registration_scopes = sso:account:access

[profile xacc-central-base]
sso_session = myorg
sso_account_id = 111111111111
sso_role_name = AWSAdministratorAccess
```

Then have the bootstrapper generate the rest of the chain from the accounts already
listed in `bootstrap_accounts.env` (the central hop, plus one `xacc-<accountid>` profile
per account, all pointing back at the `xacc-central-base` profile you just defined). It
prints to stdout, so you can review it before appending:

```bash
bash bootstrap.sh --gen-aws-config                    # review the output
bash bootstrap.sh --gen-aws-config >> ~/.aws/config   # append it once happy
```

If you named your central profile something other than `xacc-central-base`, pass it as
an argument: `bash bootstrap.sh --gen-aws-config my-central-profile`.

### Bootstrapping without re-pasting per account

This replaces steps 3-7 above. Creating the child role still has to be done with
credentials for each child account, but if you already have a profile per account (IAM
keys, or an SSO profile), you can loop over those profiles rather than pasting each set
in turn:

```bash
AWS_PROFILE=xacc-central-base bash bootstrap.sh --init
for prof in client-a client-b client-c; do          # one profile per child account
  AWS_PROFILE="$prof" bash bootstrap.sh --create-child-role
done
```

### Normal use

The generated `xacc-<accountid>` profiles chain central -> child on their own, so the
`XACC` wrapper is no longer required (it's still there if you want it). Point `--profile`
at the account you want:

```bash
aws --profile xacc-123456789012 ec2 describe-instances
```

## Adding new accounts later

1. Attach the policy to the central role using `bash bootstrap.sh --init --target $CHILDACCOUNTID`
2. Create the child role bash bootstrap.sh `--create-child-role` (Note: `--create-child-role` takes no arguments because it will just act in whichever account is currently authenticated, unless the current account is the central account)

## Removing deleted accounts

1. Comment out or delete the account ID from `./in/accounts_xacc.env`
2. Run through the full `--init` process (`bash bootstrap.sh --init`). This will remove the policies from the central role.

# Development

## Testing

Run `bash run-tests.sh`. Tests live in `tests/`: the compiler test, the
`GenerateAwsConfig` test, and `test_bootstrap_floci.sh` - an integration test that
starts its own pinned Floci emulator and runs the bootstrap flow against it (skips if
docker isn't available).

## Compiling

Run `bash compiler.sh` which compiles the log & debug libraries, the generic helper functions, and the 'roles helper functions' into one script which is what users of the library will copy and import into their projects.

The name of the compiled script is currently `xacc_library.sh` but the name can be set in `compile.env`.

After making any changes, be sure to re-compile and commit the latest file to version control.

# References

## Building your own least-privilege role

The bootstrapper sets up **full-admin** cross-account roles (the child role trusts
the central *role* and grants `*` on `*`). If your own script needs something
narrower — e.g. a read-only inventory role — assemble it from the library
primitives (`CreateRole`, `GetTrustPolicyJSON_*`, `GetPermsPolicyJSON_*`,
`OutputToJson`) instead. Two patterns worth knowing:

**1. Two trust-policy shapes.** Trust a *specific role/ARN* (tightest — use
`GetTrustPolicyJSON_AllowAssumeRole_OneOrMoreArns`), or trust an *entire account
root* and delegate the decision to that account's own IAM:

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Principal": { "AWS": "arn:aws:iam::<ACCOUNT_ID>:root" },
      "Action": "sts:AssumeRole"
    }
  ]
}
```

**2. A least-privilege permissions policy** (read-only EC2 inventory, a common
alternative to full admin) — note `List*`/`Describe*` are safe, non-mutating:

```json
{
  "Version": "2012-10-17",
  "Statement": [
    { "Effect": "Allow", "Action": "ec2:List*",     "Resource": "*" },
    { "Effect": "Allow", "Action": "ec2:Describe*", "Resource": "*" }
  ]
}
```

Feed either as the `--trust-policy-json` / `--perms-policy-json` argument to
`CreateRole`, which handles staging the JSON to a file and the `aws iam` calls.

**Running xacc/bootstrap from an EC2 instance?** Use `GetTrustPolicyJSON_EC2_Service`
to mint the trust policy for the instance role (it allows `ec2.amazonaws.com` to
assume the role). The instance then gets its credentials from IMDS, so you don't have
to paste SSO creds and there are no long-lived keys lying around. That instance role
becomes the principal that assumes the central xacc role. `CheckEC2Instance` is handy
here too, for checking you're actually on the host you expect before doing anything.

## Robust 'import' (dotsource) example

Why not simply `. xacc-library.sh` ?

It's a long story. Suffice to say, I encountered many edge cases and each line in the below example was added to solve one.
This example below is the result of finetuning and shoring up gaps over many many projects and is robust and designed to work
simply and safely across a large variety of situations and setups. Reliability, safety, visibility are concerns addressed.
Not all scripts are run ad hoc from someone's laptop, in their own time. Some are run as a scheduled task. Some only infrequently. Some across many systems. Some as one step in a critical incident response playbook for diagnosing or resolving high impact incidents. Some of those happen in the middle of the night when we are groggy or short of time. Therefore, we want our scripts to be as robust as possible. In any language, this requires a few extra lines to handle different things. In bash, we don't have a lot of the quality of life features of real languages, therefore the number of lines increases.

Two largest class of problems this solves:
1) our script is critical and mustn't fail, and the library we are sourcing isn't as important. We want to avoid the sourced library crashing our script.
2) the sourced library is critical and our script mustn't continue to run without it. A dot sourcing import can 'succeed' while actually not really working. We want to know that the function we rely on, is present - before proceeding further. If not, exit safely and visibly.
3) Clarity and visibility. Sometimes we inherit code, sometimes we have to go back to something we made 2 years ago and haven't touched, and figure out what is going on and what the heck is broken. I like to have nice well written logs to help me with this. You may not. That's ok.

### tl;dr
iykyk. The answer should be mostly self evident from reading the code.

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
