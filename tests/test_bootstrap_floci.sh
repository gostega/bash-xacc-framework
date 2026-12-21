#!/bin/bash
#
# DESCRIPTION:
#   Integration test: spins up a local Floci emulator (a free, MIT-licensed LocalStack
#   drop-in) and runs the bootstrap flow against it instead of real AWS, so we can
#   exercise the whole flow without creating or risking real accounts.
#
#   It verifies the PLUMBING and FLOW: the scripts run end to end without error and the
#   expected roles/policies actually get created. It does NOT verify IAM authorization
#   correctness - emulators don't enforce trust policies by default, so the --test-all
#   step is run for coverage but its result is informational only.
#
# SELF-CONTAINED:
#   This test pulls and starts its own pinned Floci container (default floci/floci:1.5.25)
#   on its own port, then stops it on exit. You do NOT need to start Floci yourself.
#   Floci >= 1.5.21 is required: that's the version where 'sts get-caller-identity' honours
#   the account id, which the framework relies on. Override the image with FLOCI_IMAGE.
#
# MULTIPLE ACCOUNTS, ONE INSTANCE:
#   If AWS_ACCESS_KEY_ID is exactly 12 digits, Floci uses it as the account id and isolates
#   that account's resources. So we "switch accounts" by re-exporting AWS_ACCESS_KEY_ID -
#   exactly how the real framework switches accounts (swap the env credentials).
#
# PREREQS: docker, aws cli v2 (reads AWS_ENDPOINT_URL natively), jq.
#   If docker isn't available, the test SKIPS (exits 77, which run-tests.sh counts as skipped) rather than failing.
#
# USAGE:
#   bash run-tests.sh tests/test_bootstrap_floci.sh
#   FLOCI_IMAGE=floci/floci:nightly bash run-tests.sh tests/test_bootstrap_floci.sh
##

set -o pipefail   # not -e: we handle errors ourselves and always clean up via the EXIT trap

# run from the repo root regardless of caller cwd
cd "$(dirname "${BASH_SOURCE[0]}")/.." || { echo "$0: cannot cd to repo root"; exit 1; }

##
# Emulator + test fixture config
##
FLOCI_IMAGE="${FLOCI_IMAGE:-floci/floci:1.5.25}"   # >= 1.5.21 needed for STS account ids
FLOCI_CONTAINER="${FLOCI_CONTAINER:-floci-xacc-test}"
FLOCI_PORT="${FLOCI_PORT:-4599}"                   # dedicated port; avoids clashing with a Floci on 4566

export AWS_ENDPOINT_URL="http://localhost:${FLOCI_PORT}"
export AWS_DEFAULT_REGION="${AWS_DEFAULT_REGION:-ap-southeast-2}"
export AWS_SECRET_ACCESS_KEY="test"
export AWS_PAGER=""
export AWS_MAX_ATTEMPTS=1

# Isolate from any real AWS config in the caller's shell, so only our per-call 12-digit
# AWS_ACCESS_KEY_ID reaches the emulator. A stray AWS_PROFILE, leftover AWS_SESSION_TOKEN,
# or default shared-credentials profile would otherwise override the key and collapse
# every "account" to the emulator default (000000000000).
export AWS_CONFIG_FILE=/dev/null AWS_SHARED_CREDENTIALS_FILE=/dev/null
unset AWS_PROFILE AWS_SESSION_TOKEN AWS_SECURITY_TOKEN

CENTRAL="111111111111"
CHILDREN=("222222222222" "333333333333")
CENTRAL_ROLE_NAME="devops-cross-account-admin-central-role"
CHILD_ROLE_NAME="devops-cross-account-admin-child-role"

# Tee everything (our checks + the bootstrap runs + the generated fixtures) to a single
# timestamped log in out/, so there's one place to see exactly what happened. Colours are
# disabled while teeing so the log file stays clean and greppable.
mkdir -p ./out
LOG="./out/test_bootstrap_floci.$(date +%Y%m%dT%H%M%S).log"
exec > >(tee "$LOG") 2>&1

if [[ -t 1 ]]; then green="\e[0;92m"; red="\e[0;91m"; blue="\e[0;94m"; reset="\e[0m"
else green=""; red=""; blue=""; reset=""; fi

echo "=================================================================="
echo " test_bootstrap_floci.sh  |  $(date +%Y-%m-%d_%H:%M:%S)"
echo " image: $FLOCI_IMAGE   port: $FLOCI_PORT"
echo " full log: $LOG"
echo "=================================================================="

PASS=0; FAIL=0
ok () { echo -e "  ${green}PASS${reset}: $1"; (( PASS++ )); }
no () { echo -e "  ${red}FAIL${reset}: $1"; (( FAIL++ )); }

# dump a file into the log between clear markers ($1=path, $2=label)
dump () {
  echo "----- BEGIN $2 :: $1 -----"
  if [[ -e "$1" ]]; then cat "$1"; else echo "(absent)"; fi
  echo "----- END $2 -----"
}

# run an aws command as a given 12-digit account
as () { local acct=$1; shift; AWS_ACCESS_KEY_ID=$acct aws --cli-connect-timeout 3 "$@"; }

##
# Lifecycle state + cleanup. Registered before we start anything so we always tear down.
##
TMPD=$(mktemp -d)
MANAGED_FILES=("./in/bootstrap.env" "./in/bootstrap_accounts.env" "./credentials/central_account.env" "./child_arns.csv")
declare -a BACKED_UP CREATED
STARTED_FLOCI=0

cleanup () {
  local f
  for f in "${BACKED_UP[@]:-}"; do [[ -n "$f" ]] && cp -p "$TMPD/$(echo "$f" | tr / _).bak" "$f"; done
  for f in "${CREATED[@]:-}";   do [[ -n "$f" ]] && rm -f "$f"; done
  rm -rf "$TMPD"
  if [[ "$STARTED_FLOCI" == "1" ]]; then
    echo "stopping Floci ($FLOCI_CONTAINER)"
    docker stop "$FLOCI_CONTAINER" >/dev/null 2>&1
  fi
}
trap cleanup EXIT
trap 'echo; echo "Caught CTRL+C"; exit 130' SIGINT

backup () {
  local f=$1
  if [[ -e "$f" ]]; then cp -p "$f" "$TMPD/$(echo "$f" | tr / _).bak"; BACKED_UP+=("$f"); else CREATED+=("$f"); fi
}

##
# Start our own pinned Floci (fresh --rm container, dedicated port).
##
if ! command -v docker >/dev/null 2>&1; then
  echo -e "${blue}$0: SKIP - docker not available, cannot start Floci.${reset}"
  exit 77
fi

echo -e "${blue}== starting Floci ($FLOCI_IMAGE) on :$FLOCI_PORT ==${reset}"
docker rm -f "$FLOCI_CONTAINER" >/dev/null 2>&1   # clear any leftover from an aborted run
docker pull "$FLOCI_IMAGE" || echo "  (pull failed - will try a locally cached image)"
if docker run -d --rm --name "$FLOCI_CONTAINER" -p "$FLOCI_PORT:4566" "$FLOCI_IMAGE" >/dev/null; then
  STARTED_FLOCI=1
else
  echo -e "${blue}$0: SKIP - could not start $FLOCI_IMAGE (port $FLOCI_PORT busy, or bad tag?).${reset}"
  exit 77
fi

# wait for readiness
ready=0
for (( i=1; i<=30; i++ )); do
  if as "$CENTRAL" sts get-caller-identity >/dev/null 2>&1; then echo "  Floci ready after ${i}s"; ready=1; break; fi
  sleep 1
done
if [[ "$ready" != "1" ]]; then
  echo -e "${blue}$0: SKIP - Floci did not become ready on :$FLOCI_PORT within 30s.${reset}"
  exit 77
fi

##
# Precondition: a 12-digit access key must resolve to that account id. Guards against an
# overridden FLOCI_IMAGE older than 1.5.21 (where get-caller-identity always returns the
# default). Without this, every "account" collapses to one and any PASS is meaningless.
##
seen_central=$(as "$CENTRAL" sts get-caller-identity 2>/dev/null | jq -r '.Account')
seen_child=$(as "${CHILDREN[0]}" sts get-caller-identity 2>/dev/null | jq -r '.Account')
if [[ "$seen_central" != "$CENTRAL" || "$seen_child" != "${CHILDREN[0]}" ]]; then
  echo -e "${blue}$0: SKIP - emulator is not isolating accounts by access key.${reset}"
  echo    "  asked for $CENTRAL -> got '$seen_central';  asked for ${CHILDREN[0]} -> got '$seen_child'."
  echo    "  A 12-digit AWS_ACCESS_KEY_ID should resolve to that account id; this image didn't."
  echo    "  Floci honours it in sts get-caller-identity only from v1.5.21+ - use FLOCI_IMAGE to"
  echo    "  pin a newer tag (default is floci/floci:1.5.25)."
  exit 77
fi

##
# Install test fixtures. Back up any real ./in config first, restore on exit - never
# clobber a dev box.
##
for f in "${MANAGED_FILES[@]}"; do backup "$f"; done
mkdir -p ./in ./credentials

cat > ./in/bootstrap.env <<EOF
XACC_CENTRAL_ACCOUNT_ID="$CENTRAL"
ADMIN_USER_ARNS=( "arn:aws:iam::${CENTRAL}:root" "arn:aws:iam::${CENTRAL}:user/second-admin" )
XACC_CENTRAL_ROLE_NAME="$CENTRAL_ROLE_NAME"
XACC_CENTRAL_ROLE_ARN="arn:aws:iam::\${XACC_CENTRAL_ACCOUNT_ID}:role/\${XACC_CENTRAL_ROLE_NAME}"
BOOTSTRAP_CENTRAL_PERMS_POLICY_PREFIX="devops-cross-account-admin"
BOOTSTRAP_CENTRAL_TRUST_POLICY_NAME="devops-trust-certain-sso-accounts"
CENTRAL_ROLE_SESSION_NAME="crossaccountadmin"
CENTRAL_ROLE_ASSUMED_ARN="arn:aws:sts::\${XACC_CENTRAL_ACCOUNT_ID}:assumed-role/\${XACC_CENTRAL_ROLE_NAME}/\${CENTRAL_ROLE_SESSION_NAME}"
CHILD_ROLE_NAME="$CHILD_ROLE_NAME"
CHILD_TRUST_POLICY_NAME="devops-cross-account-admin"
CHILD_PERMS_POLICY_NAME="devops-cross-account-admin"
EOF

{
  echo "MANAGED_ACCOUNTS_XACC_DOTENV=("
  for c in "${CHILDREN[@]}"; do echo "  \"$c\""; done
  echo ")"
} > ./in/bootstrap_accounts.env

# keep the central creds file absent so CreateChildRole skips its own self-test
# (we exercise assumption separately via --test-all below)
rm -f ./credentials/central_account.env

# record the temporary fixtures in the log so everything is in one place
echo
echo -e "${blue}### Generated input fixtures (temporary - restored on exit) ###${reset}"
dump ./in/bootstrap.env          "bootstrap.env"
dump ./in/bootstrap_accounts.env "bootstrap_accounts.env"
echo

BL="${BOOTSTRAP_LOGLEVEL:-warn}"   # quiet by default; set BOOTSTRAP_LOGLEVEL=info for detail

##
# 1. --init  (as the central account): create central role + per-child policies
##
echo -e "${blue}== --init (central $CENTRAL) ==${reset}"
if AWS_ACCESS_KEY_ID=$CENTRAL ENV_LOGLEVEL=$BL bash ./bootstrap.sh --init; then
  ok "bootstrap --init exited 0"
else
  no "bootstrap --init exited $?"
fi
as "$CENTRAL" iam get-role --role-name "$CENTRAL_ROLE_NAME" >/dev/null 2>&1 \
  && ok "central role exists" || no "central role missing"
npol=$(as "$CENTRAL" iam list-role-policies --role-name "$CENTRAL_ROLE_NAME" 2>/dev/null | jq -r '.PolicyNames | length' 2>/dev/null)
[[ "${npol:-0}" -ge "${#CHILDREN[@]}" ]] \
  && ok "central role has a policy per child ($npol >= ${#CHILDREN[@]})" \
  || no "central role policy count is ${npol:-0}, expected >= ${#CHILDREN[@]}"

# Two admins must become two principals. Joined into one string ("arn1 arn2") IAM rejects
# the policy; Floci accepts it, so check the shape here rather than rely on an error.
nprin=$(as "$CENTRAL" iam get-role --role-name "$CENTRAL_ROLE_NAME" 2>/dev/null \
  | jq -r '.Role.AssumeRolePolicyDocument | if type == "string" then fromjson else . end | .Statement[0].Principal.AWS | if type == "array" then length else 1 end' 2>/dev/null)
[[ "$nprin" == "2" ]] \
  && ok "central role trusts both admins as separate principals" \
  || no "central role trust has ${nprin:-?} principal(s), expected 2"

##
# 2. --create-child-role  (once per child account, switching account via the access key)
#    Note: CreateChildRole sleeps ~10s per call waiting on 'iam wait role-exists',
#    so this step takes a little while.
##
for c in "${CHILDREN[@]}"; do
  echo -e "${blue}== --create-child-role (child $c) ==${reset}"
  if AWS_ACCESS_KEY_ID=$c ENV_LOGLEVEL=$BL bash ./bootstrap.sh --create-child-role; then
    ok "child $c: --create-child-role exited 0"
  else
    no "child $c: --create-child-role exited $?"
  fi
  as "$c" iam get-role --role-name "$CHILD_ROLE_NAME" >/dev/null 2>&1 \
    && ok "child $c: child role exists" || no "child $c: child role missing"
done

##
# 3. --test-all  (as central): assume central -> assume child -> ec2 describe.
#    INFORMATIONAL ONLY - depends on whether the emulator enforces IAM and re-maps
#    the account on assume-role, which we don't rely on here.
##
echo -e "${blue}== --test-all (central $CENTRAL) [informational] ==${reset}"
if AWS_ACCESS_KEY_ID=$CENTRAL ENV_LOGLEVEL=info bash ./bootstrap.sh --test-all; then
  echo "  INFO: --test-all exited 0"
else
  echo "  INFO: --test-all exited non-zero (expected if the emulator doesn't enforce/remap auth)"
fi

##
# 4. --delete-child-role and --delete-central-role. The central role carries one inline
#    policy per child, and deleting it used to fail as soon as there was more than one.
##
c="${CHILDREN[0]}"
echo -e "${blue}== --delete-child-role (child $c) ==${reset}"
if AWS_ACCESS_KEY_ID=$c ENV_LOGLEVEL=$BL bash ./bootstrap.sh --delete-child-role; then
  ok "child $c: --delete-child-role exited 0"
else
  no "child $c: --delete-child-role exited $?"
fi
as "$c" iam get-role --role-name "$CHILD_ROLE_NAME" >/dev/null 2>&1 \
  && no "child $c: child role still exists" || ok "child $c: child role deleted"

echo -e "${blue}== --delete-central-role (central $CENTRAL, ${npol:-?} policies) ==${reset}"
if AWS_ACCESS_KEY_ID=$CENTRAL ENV_LOGLEVEL=$BL bash ./bootstrap.sh --delete-central-role; then
  ok "--delete-central-role exited 0"
else
  no "--delete-central-role exited $?"
fi
as "$CENTRAL" iam get-role --role-name "$CENTRAL_ROLE_NAME" >/dev/null 2>&1 \
  && no "central role still exists" || ok "central role deleted"

##
# Summary
##
echo
echo "full log: $LOG"
if [[ $FAIL -eq 0 ]]; then
  echo -e "${green}$0: all $PASS plumbing checks passed.${reset}"
  exit 0
else
  echo -e "${red}$0: $FAIL of $((PASS + FAIL)) checks failed.${reset}"
  exit 1
fi
