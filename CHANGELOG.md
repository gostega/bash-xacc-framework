## 1.11.0 - bugfix and quality release [2026-12-21]

- meta: renamed to bash-xacc-framework, alongside bash-log-library and bash-debug-library. The project now lives at https://github.com/gostega/bash-xacc-framework

- fix: [`bootstrap.sh`] a central role trusting two or more admins got a malformed trust policy (both ARNs in one principal string), which IAM rejects, so `--init` failed with the example config. Each admin is now its own principal.
- fix: [`bootstrap.sh`] `--delete-central-role` failed whenever there was more than one managed account; it now deletes every inline policy, then the role. `--delete-child-role` likewise.
- fix: [`XACC`] the documented `-t`, `-c` and `--target-account` flags weren't parsed, and `--no-verify` did nothing. Errors and `--help` now `return` instead of `exit`, which closed the interactive shell the library was sourced into. The command runs with a quoted `eval`, so redirects, pipes and escaped spaces work.
- fix: [`AssumeRole`] a `--profile` given once stuck to every later call in the same shell. The already-assumed check never matched (it compared a role ARN with a session ARN), so it cost an API call each time and a second `XACC` in one shell tried to assume the central role from itself.
- fix: [`CheckRoleExists`] reported a missing role as existing (with an empty ARN) in scripts without `pipefail`.
- fix: [`CreateRole`] failed in a directory without `./out/results`; attached the permissions policy even when creating the role had failed; called `exit` on bad arguments.
- fix: [`bootstrap.sh`] `--create-child-role` exited 0 when creating the role failed and 2 when its test passed. Exit codes are now documented in `--help`; `--test-all` exits non-zero when any account fails.
- fix: [`bootstrap.sh`] `--test <ACCOUNTID>` and `--version` worked as documented only in the help text. `--help` and `--version` now work before any config exists. `--attach-central-perms-policy` honours a `--dry-run` given after it. Unexpected arguments are an error rather than silently ignored.
- fix: [`TestSetup`] used a hardcoded child role name and region instead of `XACC_CHILD_ROLE_NAME` and `AWS_REGION`.
- fix: [`example/demo.sh`] `--test --target-child-account ID` never passed the account on.
- fix: the compiled library set a global `__usage` (help text from another project), overwriting the calling script's own. It is now `__usage_xacc_library`, describing this library.
- dev: `run-tests.sh` ran only the first test file, passing the others to it as arguments, and counted a skipped test as passed. All `tests/test_*.sh` now run; a skip (exit 77) is reported as skipped.
- dev: add `tests/test_library.sh`, unit tests with a stand-in `aws`, one check per bug above. The Floci test now uses two admins and covers both deletes.
- dev: bundle bash-log-library 3.10.3 and bash-debug-library 3.2.1.
- meta: add `Makefile` (`build`, `test`, `lint`, `run`, `release`), CI running lint and tests on every push, `AGENTS.md`, `spec.md` and `docs/design.md`. The release workflow checks the tag matches `./version`.
- doc: README: replace the placeholder wiki links with a diagram, finish the first-steps example, correct the removing-accounts steps (`--init` doesn't remove policies), use a placeholder SSO permission-set id in example output.

Upgrade: manual step - replace your copy of `xacc_library.sh` with the one attached to the release. Scripts that read the library's `__usage` variable should read `__usage_xacc_library`. No change to roles or policies already deployed.

## 1.10.0 - feature and dev release [2026-06-18]

- feat: [`bootstrap.sh`, `roles_helper_functions.sh`] add `--gen-aws-config [source-profile]` (`GenerateAwsConfig`) to emit the central hop plus one `xacc-<accountid>` profile per managed account, so the aws cli chains the central -> child assumption natively and you don't re-paste credentials each time. Credential-source-agnostic: the `source-profile` you point it at can be IAM access keys, an SSO profile, env credentials, or an instance role — the accounts do not need to share an Organization, Control Tower, or SSO
- dev: local integration testing against a Floci emulator — `tests/test_bootstrap_floci.sh` spins up its own pinned Floci (>= 1.5.21, for STS account-id support), runs the full bootstrap flow (`--init`, `--create-child-role`, `--test-all`) with no real AWS and no risk, switching accounts via the 12-digit `AWS_ACCESS_KEY_ID`; logs to `out/`, restores any real `./in` config, and skips if docker is absent
- refactor: [`roles_helper_functions.sh`] remove superseded duplicate functions `AttachPermsPolicyToCentralRole` and `CreateRoleInChildAccountAndAttachPolicy` (forks of bootstrap's `AttachPolicyToCentralRole` / `CreateChildRole`), plus the two EC2-inventory generators only they used (`GetPermsPolicyJSON_EC2_List_Describe`, `GetTrustPolicyJSON_AllowAssumeRole_SpecificAccount`) — ~236 lines
- fix: [`roles_helper_functions.sh`] point remaining inventory-flavoured defaults at `XACC_CENTRAL_ACCOUNT_ID` instead of the `222222222222` placeholder, with `:?` fail-loud guards; fix a copy-paste comment on `GetPermsPolicyJSON_FullAdmin`
- test: add `tests/test_gen_aws_config.sh` covering `GenerateAwsConfig` output
- doc: [README] add an auditor note (this repo is a library — uncalled functions are API surface, not dead code), a "Building your own least-privilege role" section preserving the reusable policy templates, document `GetTrustPolicyJSON_EC2_Service` (run from EC2 via IMDS), and document the `~/.aws/config` role-chaining workflow (any credential source, no Control Tower/SSO required)

## 1.9.0 - feature release [2026-06-16]

- feat: generate `xacc_library.sh` in CI and attach it to GitHub releases (`.github/workflows/release.yml`); the compiled artifact is no longer committed to the repo
- fix: [`bootstrap.sh`] resolve `./in`, `./util`, `./out` relative to the script dir so it works when launched from any cwd
- fix: [`bootstrap.sh`] guard `source` of the accounts file the same way as `bootstrap.env`
- meta: add MIT LICENSE
- dev: remove previous log library version `bash_log_library_3.10.1.sh`
- security: scrub real account IDs, ARNs, internal emails and hostnames from sources and demo output; provide `.example` config files instead

## 1.8.1 - bugfix release [2023-06-21]

- fix: Fix #3 (broken `--init` and `--create-child-role` due to partial variable rename)

Misc others:

- Add validation check for managed accounts variable
- Remove redundant code (admins are taken from bootstrap.env)
- Add note about command to run to get admin arn

## 1.8.0 - quality release [2023-06-21]

- doc: Add further examples to README
- dev: Logging and comment improvements
- UI: Change CheckAWSAuth failure to Warning for better visibility
- dev: Move auth check into library function

## 1.7.0 - feature release [2023-06-19]

- feat: moved `AssumeXACCAdmin` and `AssumeXACCChild` from `bootstrap.sh` into `roles_helper_functions.sh`
- feat: Implemented `XACC` wrapper function
- feat: Created working demo using two methods. 1) Run a command with the `XACC` wrapper 2) run a command by using `AssumeXACCAdmin` and `AssumeXACCChild`
- dev: [`bootstrap.sh`] move `TestSetup` and `TestAll` functions into `role_helper_functions.sh` to become reusable as part of the xacc library.
- dev: Updated `bootstrap.sh` to support changes in `1.7.0` release of `xacc_library.sh`
- feat: Add simpler demo script (`demo-simple.sh`)

## 1.6.0 - feature release [2023-06-16]

- feat: [Resolves #1] Added `--target-child-account|--target`
- feat: Finished incomplete implementation of `--dry-run`, fixed DryRun() printouts & logic
- fix: Removed `--preview` as an alias for `--dry-run` as it was just confusing.
- dev: Various minor commenting, printout wording improvements.

## 1.5.0 - quality release [2023-06-16]

- doc: Update README with a bunch of usage info and other helpful information.
- dev: [`bootstrap.sh`] Improve robustness and portability of Import block
- dev: [`bootstrap.sh`] Improve clarity of printouts
- doc: [`bootstrap.sh`] Update script name in usage info to reflect name change (->`bootstrap.sh`).
- dev: Bump log library to 3.10.2 (minor printout typo fix)
- dev: [`packagelock`] Quote all values, not just strings (for consistency)

## 1.4.3 - bugfix release [2022-12-21]

- fix: [bootstrap.sh] fix imports of helper scripts and libraries
- fix: [bootstrap.sh] fix missing ./out/\* folders

## 1.4.2 - bugfix release [2022-12-21]

- fix: fixed loglevel getting overridden to INFO and ignoring environment settings

## 1.4.0 - feature release [2022-12-21]

- feat: add --local flag to allow testing with local sso credentials rather than on the ec2 instance

## 1.3.0 - feature release [2022-11-29]

- feat: make AttachCentralRolePolicies aware of `--limit`

## 1.2.0 - feature release [2022-11-15]

- feat: add `--version` flag
- dev: bump compiler version to 2.9.0
- dev: improve `deploy.sh` printout
- dev: add support for post deploy hook to `deploy.sh`

## 1.0.1 - bugfix release [2022-11-13]

- fix: usage info not present in compiled version
- meta: added framekwork for including usage info for utilities such as deploy and compile

## 1.0.0 - major release [2022-11-11]

- Works: cycles through a list of accounts, assumes the role (if we have permissions) and retrieves json
- Deletes json and error log files from ./out/json/ and ./out/errors when starting script
- added compile.sh and compile.env to compile into a single script file for easy deployment
- added tests/test_compile.sh to test this
- added deploy.sh and deploy.env to quickly deploy the file to the target host
- added `PROJECT_NAME` to packagelock which gets used by helper utilities such as compile.sh and deploy.sh

### PLANNED

- extend main.sh to take modules as arguments to the loop: this wil allow performaing custom bulk operations across all the accounts, using th robust logic and handling developed in this script. For example, loop all accounts to do the initial role and trust policy setup.

## 0.3.0 - fix and feature release [2022-11-10]

- fix: cleanup function not deleting files properly
- fix: stopped running cleanup on CTRL-C and script crash (to retain log files for debugging)
- feat: add preview mode [-p|--preview] which runs through the list of accounts without calling AWS commands
- dev: general cleanup
- fix: cleanup not honouring `ENV_QUIET_CLEANUP` when set to true.

## 0.2.1 - bugfix release [2022-11-10]

- fix mangling of some accountnames and IDs due to `IFS` placement

## 0.2.0 - dev release [2022-11-10]

- bumped log library version to 3.10.1 to fix import bug
- renamed debug library file to reflect changes made (3.2.0)
- removed some unecessary debug printouts from `assume-role.sh`

## 0.1.0 - init release [2022-10-19]

- initialised repo and started work

Changelog headings template:

```log
## x.x.x - bugfix release [2022-10-19]
## x.x.x - feature release [2022-10-19]
## x.x.x - tuning release [2022-10-19]
```
