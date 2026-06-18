#!/bin/bash
#
# DESCRIPTION:
#   Unit self-check for GenerateAwsConfig. Pure string generation - no AWS, no
#   emulator, no network. Sources the library, runs the generator with fixture
#   values, and asserts the emitted ~/.aws/config is well-formed and chains
#   sso -> central -> child for every managed account.
#
# USAGE:
#   bash run-tests.sh tests/test_gen_aws_config.sh
##
set -o pipefail

# run from repo root regardless of caller cwd
cd "$(dirname "${BASH_SOURCE[0]}")/.." || { echo "$0: cannot cd to repo root"; exit 1; }

PASS=0; FAIL=0
ok () { echo "  PASS: $1"; (( PASS++ )); }
no () { echo "  FAIL: $1"; (( FAIL++ )); }

# fixture inputs the generator reads from the environment
export XACC_CENTRAL_ACCOUNT_ID="111111111111"
export XACC_CENTRAL_ROLE_ARN="arn:aws:iam::111111111111:role/devops-cross-account-admin-central-role"
export XACC_CHILD_ROLE_NAME="devops-cross-account-admin-child-role"
MANAGED_ACCOUNTS=("222222222222" "333333333333")

# shellcheck disable=SC1091
source ./util/roles_helper_functions.sh

# default invocation: no args, the source_profile defaults to xacc-central-base
out=$(GenerateAwsConfig) || { echo "$0: generator exited non-zero"; exit 1; }

grep -q '^\[sso-session'  <<<"$out" && no "should NOT emit any sso-specific block (auth method is the user's)" \
  || ok "emits no sso-specific block - stays auth-method-agnostic"
grep -q 'sso_session'     <<<"$out" && no "should NOT hardcode sso_session" || ok "does not hardcode sso_session"
grep -q '^\[profile xacc-central\]'           <<<"$out" && ok "emits xacc-central profile"               || no "missing xacc-central profile"
grep -q 'source_profile = xacc-central-base$' <<<"$out" && ok "central chains off the default base profile" || no "central not chained to xacc-central-base"
grep -q '^\[profile xacc-222222222222\]'      <<<"$out" && ok "emits a profile for child 222222222222"   || no "missing child 222222222222"
grep -q '^\[profile xacc-333333333333\]'      <<<"$out" && ok "emits a profile for child 333333333333"   || no "missing child 333333333333"

# every child must chain through central (count source_profile=xacc-central == num children)
n=$(grep -c 'source_profile = xacc-central$' <<<"$out")
[[ "$n" -eq "${#MANAGED_ACCOUNTS[@]}" ]] && ok "all ${#MANAGED_ACCOUNTS[@]} children chain through central" \
  || no "expected ${#MANAGED_ACCOUNTS[@]} children chained through central, got $n"

# a custom source-profile name must be honoured (the MSP / IAM-keys case)
out2=$(GenerateAwsConfig my-central-keys)
grep -q 'source_profile = my-central-keys$' <<<"$out2" && ok "honours a custom source-profile argument" \
  || no "custom source-profile argument ignored"

echo
if [[ $FAIL -eq 0 ]]; then echo "$0: all $PASS checks passed."; exit 0
else echo "$0: $FAIL of $((PASS + FAIL)) checks failed."; exit 1; fi
