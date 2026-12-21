# bash-xacc-framework: spec

## What it's for

Running AWS CLI commands and configuration changes across many AWS accounts from bash,
without pasting credentials or completing an SSO login for each account.

You authenticate once, to a central account. The library assumes a central role there,
then a role in each managed ("child") account, and runs your command in each. The
bootstrapper sets those roles up. The accounts don't have to share an AWS Organization,
Control Tower or SSO: the trust between them is plain IAM, which is what lets an MSP
manage client accounts that sit outside its own organisation.

## MVP line (met since 1.7.0)

- `bootstrap.sh` creates the central role (trusting named admins) and, run once in each
  child account, a child role trusting the central role. It can test and delete them.
- The library assumes the central role, then a child role, and runs a command there:
  `XACC --target ACCOUNTID --command '...'`, or the lower-level `AssumeXACCAdmin` and
  `AssumeXACCChild` for scripts that want more control.
- One file to copy into a project (`xacc_library.sh`), built and attached to each release.
- Works sourced into a script or an interactive shell, and never closes the shell it is
  sourced into.
- `GenerateAwsConfig` emits `~/.aws/config` profiles for the same chain, so the AWS CLI
  can do the assumption itself (since 1.10.0).

## Non-goals

- **Least-privilege roles out of the box.** The bootstrapper creates full-admin child
  roles. The library has the primitives to build narrower ones (see the README), but
  choosing the permissions is the caller's job.
- **Account discovery.** The managed accounts are a list you maintain. Reading them from
  AWS Organizations would tie the framework to Organizations, which it deliberately
  doesn't need.
- **Managing credentials for the central account.** How you authenticate there (keys,
  SSO, an instance role) is up to you.
- **Infrastructure as code.** This is for operators running bulk commands. Long-lived
  role setup that a team maintains belongs in Terraform or CloudFormation.
- **Shells other than bash 4+.**
