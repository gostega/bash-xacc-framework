# How to use the demo

1. Paste admin credentials for the central account into the shell (from SSO, an access key, or wherever you obtain them)
2. Run various commands
3. Look at the code and code comments in the `demo.sh` for explanation on how to use the `xacc_library`

# Example commands:

## `--help`

Shows available commands with information about each.
Note: prefix the script with `ENV_LOGLEVEL=verbose` (or `=debug`) for more detail when running.

## `--test-all`

Command: `bash example/demo.sh --test-all`

### Explanation

This tests that

1. The script has been told about a list of accounts to operate on (via the MANAGED_ACCOUNTS varaible)
2. All the provided child accounts defined in `MANAGED_ACCOUNTS` are accessible.

### Expected Output

```log
$ bash example/demo.sh --test-all
./example/demo.sh:2038 | 2023-06-20_14:38:41 | INFO | TestAll: Testing 2 accounts (using MANAGED_ACCOUNTS variable defined by parent script).
./example/demo.sh:2058 | 2023-06-20_14:38:45 | ERR! | TestAll: 123456789123 Failed
./example/demo.sh:2055 | 2023-06-20_14:38:49 | INFO | TestAll: 333333333333 Passed
```

The `123456789123` fails because it's not a valid AWS account.

## `--manual`

**Command**: `bash example/demo.sh --manual`

**Explanation**: See code comment header for `ManualMethod` function in `demo.sh`

### Expected output

```log
$ bash example/demo.sh --manual
111111111111
./example/demo.sh:134 | 2023-06-20_14:38:16 | INFO | ManualMethod: Assuming central cross account admin role...
./example/demo.sh:136 | 2023-06-20_14:38:17 | INFO | ManualMethod: Successfully assumed central cross account admin role.
./example/demo.sh:148 | 2023-06-20_14:38:17 | INFO | ManualMethod: Starting on child roles
./example/demo.sh:154 | 2023-06-20_14:38:18 | INFO | ManualMethod: Processing child account #0, '123456789123'
./example/demo.sh:155 | 2023-06-20_14:38:18 | INFO | ManualMethod: Command to run: aws s3 ls

An error occurred (AccessDenied) when calling the AssumeRole operation: User: arn:aws:sts::111111111111:assumed-role/devops-cross-account-admin-central-role/crossaccountadmin is not authorized to perform: sts:AssumeRole on resource: arn:aws:iam::123456789123:role/devops-cross-account-admin-child-role
./example/demo.sh:161 | 2023-06-20_14:38:19 | ERR! | ManualMethod: Failed to run aws s3 ls in 123456789123. Return code: '254'. Details, if any: ''
./example/demo.sh:154 | 2023-06-20_14:38:19 | INFO | ManualMethod: Processing child account #1, '333333333333'
./example/demo.sh:155 | 2023-06-20_14:38:19 | INFO | ManualMethod: Command to run: aws s3 ls
./example/demo.sh:159 | 2023-06-20_14:38:20 | INFO | ManualMethod: Successfully ran aws s3 ls in account 333333333333
```

## `--wrapper`

**Command**: `bash example/demo.sh --wrapper`

**Explanation**: See code comment header for `WrapperMethod` function in `demo.sh`

### Expected Output

```log
$ bash example/demo.sh --wrapper
111111111111
./example/demo.sh:204 | 2023-06-20_14:38:29 | INFO | WrapperMethod: Assuming central cross account admin role...
./example/demo.sh:216 | 2023-06-20_14:38:29 | INFO | WrapperMethod: Starting on child roles
./example/demo.sh:219 | 2023-06-20_14:38:29 | INFO | WrapperMethod: Processing child account #0, '123456789123'
./example/demo.sh:220 | 2023-06-20_14:38:29 | INFO | WrapperMethod: Command to run: aws s3 ls
./example/demo.sh:1254 | 2023-06-20_14:38:30 | INFO | XACC: Successfully assumed central cross account admin role.
./example/demo.sh:1263 | 2023-06-20_14:38:32 | INFO | XACC: Processing child account '123456789123'
./example/demo.sh:1264 | 2023-06-20_14:38:32 | INFO | XACC: Command to run: aws s3 ls

An error occurred (AccessDenied) when calling the AssumeRole operation: User: arn:aws:sts::111111111111:assumed-role/devops-cross-account-admin-central-role/crossaccountadmin is not authorized to perform: sts:AssumeRole on resource: arn:aws:iam::123456789123:role/devops-cross-account-admin-child-role
./example/demo.sh:1271 | 2023-06-20_14:38:33 | ERR! | XACC: Failed to run aws s3 ls in 123456789123. Return code: '254'. Details, if any: ''
./example/demo.sh:224 | 2023-06-20_14:38:33 | INFO | WrapperMethod: Successfully ran aws s3 ls in account 123456789123
./example/demo.sh:227 | 2023-06-20_14:38:33 | INFO | WrapperMethod: Output:

./example/demo.sh:219 | 2023-06-20_14:38:33 | INFO | WrapperMethod: Processing child account #1, '333333333333'
./example/demo.sh:220 | 2023-06-20_14:38:33 | INFO | WrapperMethod: Command to run: aws s3 ls
./example/demo.sh:1254 | 2023-06-20_14:38:33 | INFO | XACC: Successfully assumed central cross account admin role.
./example/demo.sh:1263 | 2023-06-20_14:38:35 | INFO | XACC: Processing child account '333333333333'
./example/demo.sh:1264 | 2023-06-20_14:38:35 | INFO | XACC: Command to run: aws s3 ls
./example/demo.sh:1269 | 2023-06-20_14:38:37 | INFO | XACC: Successfully ran aws s3 ls in account 333333333333
./example/demo.sh:224 | 2023-06-20_14:38:37 | INFO | WrapperMethod: Successfully ran aws s3 ls in account 333333333333
./example/demo.sh:227 | 2023-06-20_14:38:37 | INFO | WrapperMethod: Output:
2023-06-09 16:40:39 example-app-assets
2023-06-09 11:06:43 example-deploy-artifacts
2022-09-07 16:03:34 example-backups-bucket
2022-03-18 14:46:25 elasticbeanstalk-ap-southeast-2-333333333333
2021-12-10 12:27:21 sagemaker-studio-333333333333-examplehash
2023-06-13 09:34:49 example-storage
```
