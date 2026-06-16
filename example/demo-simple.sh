#!/bin/bash

##
# A very simple demo
##

#########################################
# Initialise Values and Imports
#########################################
# These variables are required by the xacc_library.sh
export XACC_CENTRAL_ACCOUNT_ID="111111111111" # The aws account id of the central account
declare -a MANAGED_ACCOUNTS # A list of all AWS accounts which we care about for this script.
export MANAGED_ACCOUNTS=(
    123456789123 # example account id (tests on this will fail)
    333333333333 # RnD account ID
)

# Import the xacc_library
SCRIPT_PATH=$(dirname "${BASH_SOURCE[0]}")
source "$SCRIPT_PATH/../xacc_library.sh" || { echo "Failed to import xacc library"; exit 1; }


#########################################
# Script Body
#########################################

# The command you want to Run
command="aws s3 ls"

for child_account_id in "${MANAGED_ACCOUNTS[@]}"; do

  # Call the command
  # Important to do this in a sub shell so we don't lose our current credentials
  result=$(XACC --target "$child_account_id" --command "$command")

  # Print the result
  echo "$result"

done

