#!/bin/bash
#
# DESCRIPTION:
#   Unit tests for util/roles_helper_functions.sh. No AWS and no docker: `aws` is replaced
#   by a shell function that answers from canned json and records how it was called.
#   Each check guards a bug that once shipped; the comment on it says which.
#
# USAGE:
#   bash run-tests.sh tests/test_library.sh
##

set -o pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.." || { echo "$0: cannot cd to repo root"; exit 1; }

PASS=0; FAIL=0
ok () { echo "  PASS: $1"; (( ++PASS )); }
no () { echo "  FAIL: $1"; (( ++FAIL )); }
check () { local label=$1; shift; if "$@"; then ok "$label"; else no "$label"; fi; }
# true if the given script, run in a fresh bash that sources the library, prints "still here"
# - i.e. whatever it called returned instead of exiting
survives () { [[ "$(bash -c "source ./util/roles_helper_functions.sh 2>/dev/null; $1; echo still here" 2>/dev/null)" == *"still here"* ]]; }
fails () { ! "$@" >/dev/null 2>&1; }

export XACC_CENTRAL_ACCOUNT_ID="111111111111"
export ENV_LOGLEVEL=error
# shellcheck source=/dev/null
source ./util/roles_helper_functions.sh

##
# A stand-in aws cli. AWS_STUB_IDENTITY is what get-caller-identity reports; every call is
# appended to AWS_STUB_CALLS so a check can see the arguments it was given.
##
AWS_STUB_CALLS=$(mktemp)
trap 'rm -f "$AWS_STUB_CALLS"' EXIT
aws () {
  echo "$*" >> "$AWS_STUB_CALLS"
  case "$1 $2" in
    "sts get-caller-identity")
      [[ -n "$AWS_STUB_IDENTITY" ]] || return 255
      echo "{\"Account\": \"${AWS_STUB_IDENTITY_ACCOUNT:-111111111111}\", \"Arn\": \"$AWS_STUB_IDENTITY\"}" ;;
    "sts assume-role")
      echo '{"Credentials": {"AccessKeyId": "AKIATEST", "SecretAccessKey": "secret", "SessionToken": "token"}}' ;;
    "iam get-role")
      [[ "$4" == "existing-role" ]] || { echo "NoSuchEntity" >&2; return 254; }
      echo '{"Role": {"Arn": "arn:aws:iam::111111111111:role/existing-role"}}' ;;
    *) echo "{}" ;;
  esac
}

echo "== trust policy principals"
# Two admins used to come out as ONE principal string "arn1 arn2", which IAM rejects.
policy=$(GetTrustPolicyJSON_AllowAssumeRole_OneOrMoreArns "arn:aws:iam::1:user/a" "arn:aws:iam::1:user/b")
check "two arns as two arguments -> two principals" \
  test "$(jq -c '.Statement[0].Principal.AWS' <<< "$policy")" == '["arn:aws:iam::1:user/a","arn:aws:iam::1:user/b"]'
policy=$(GetTrustPolicyJSON_AllowAssumeRole_OneOrMoreArns "arn:aws:iam::1:user/a arn:aws:iam::1:user/b")
check "two arns in one string (older calling style) -> two principals" \
  test "$(jq '.Statement[0].Principal.AWS | length' <<< "$policy")" == 2
policy=$(GetTrustPolicyJSON_AllowAssumeRole_OneOrMoreArns "arn:aws:iam::1:role/central")
check "one arn -> one principal" \
  test "$(jq -c '.Statement[0].Principal.AWS' <<< "$policy")" == '["arn:aws:iam::1:role/central"]'

echo "== CheckRoleExists"
# Without pipefail, 'aws | jq' returned jq's status, so a missing role read as existing.
check "missing role returns non-zero, even without pipefail" \
  bash -c 'set +o pipefail; source ./util/roles_helper_functions.sh 2>/dev/null
           aws () { echo NoSuchEntity >&2; return 254; }
           ! CheckRoleExists no-such-role 2>/dev/null'
check "existing role returns its arn" \
  test "$(CheckRoleExists existing-role 2>/dev/null)" == "arn:aws:iam::111111111111:role/existing-role"

echo "== ARN comparison"
check "assumed-role session arn maps to its role arn" \
  test "$(RoleArnFromAssumedArn arn:aws:sts::111111111111:assumed-role/central-role/session1)" == "arn:aws:iam::111111111111:role/central-role"
check "role path is ignored, as assumed-role arns carry none" \
  test "$(RoleArnWithoutPath arn:aws:iam::111111111111:role/team/ops/central-role)" == "arn:aws:iam::111111111111:role/central-role"

echo "== AssumeRole"
# The already-assumed check compared an iam role arn with an sts session arn, so it never matched.
: > "$AWS_STUB_CALLS"
AWS_STUB_IDENTITY="arn:aws:sts::111111111111:assumed-role/central-role/crossaccountadmin"
AssumeRole --role-arn arn:aws:iam::111111111111:role/central-role 2>/dev/null
check "already in the role -> no assume-role call" \
  bash -c "! grep -q 'sts assume-role' '$AWS_STUB_CALLS'"

# PARAM_PROFILE and profileflag were globals, so one --profile stuck to every later call.
: > "$AWS_STUB_CALLS"
AWS_STUB_IDENTITY="arn:aws:iam::111111111111:user/someone"
AssumeRole --no-verify --role-arn arn:aws:iam::222222222222:role/child --profile first 2>/dev/null
AssumeRole --no-verify --role-arn arn:aws:iam::333333333333:role/child 2>/dev/null
check "first call used its --profile" \
  bash -c "grep 'role/child' '$AWS_STUB_CALLS' | head -1 | grep -q -- '--profile first'"
check "second call did not inherit it" \
  bash -c "grep '333333333333' '$AWS_STUB_CALLS' | grep -vq -- '--profile'"
check "credentials exported" test "$AWS_ACCESS_KEY_ID" == "AKIATEST"
unset AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN

check "missing --role-arn is an error" fails AssumeRole --no-verify

echo "== XACC argument handling"
# XACC used to 'exit' on a bad flag, closing the interactive shell the library was sourced into.
check "unsupported flag returns, without exiting the shell" survives "XACC --bogus"
check "--help returns without exiting the shell" survives "XACC --help"
check "unsupported flag is an error" fails XACC --bogus
check "missing --command is an error" fails XACC -t 222222222222

# -t and -c were documented but not parsed.
AWS_STUB_IDENTITY="arn:aws:sts::111111111111:assumed-role/devops-cross-account-admin-central-role/crossaccountadmin"
out=$(XACC -t 222222222222 -c 'echo "ran with  two  spaces" | tr a-z A-Z' 2>/dev/null)
check "-t/-c run the command, with pipes and quoting intact" test "$out" == "RAN WITH  TWO  SPACES"
out=$(XACC --target-account 222222222222 --command 'echo ok' 2>/dev/null)
check "--target-account/--command accepted" test "$out" == "ok"

echo "== CreateRole"
tmp=$(mktemp -d)
check "missing --role-name returns without exiting the shell" survives "CreateRole --trust-policy-name t --trust-policy-json '{}'"
check "missing --role-name is an error" fails CreateRole --trust-policy-name t --trust-policy-json '{}'
# ./out/results was never created, so the response could not be saved in a fresh directory
( cd "$tmp" && CreateRole --role-name new-role --trust-policy-name t --trust-policy-json '{"a":1}' >/dev/null 2>&1 )
check "creates ./out/results in a fresh directory" test -d "$tmp/out/results"
rm -rf "$tmp"

echo
if [[ $FAIL -eq 0 ]]; then
  echo "$0: all $PASS checks passed."
  exit 0
else
  echo "$0: $FAIL of $((PASS + FAIL)) checks failed."
  exit 1
fi
