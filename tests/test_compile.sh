#!/bin/bash
#
# standard header
set -eo pipefail

##########################################################
# standard individual test file template

trap 'catch_err $? $LINENO' ERR
trap 'catch_ctrl_c $? $LINENO' SIGINT

catch_ctrl_c () {
  echo -e "\nCaught CTRL+C. Running cleanup..."
  cleanup # run the cleanup () function
  echo "Exiting..."
  exit 0
}

catch_err () {
    echo "catching!"
    if [ "$1" != "0" ]; then
        echo "$0: Caught ERR. Return code $1 occurred on line $2. Running cleanup function.."
        cleanup # run the cleanup () function
        echo "$0: exiting with the exit code we caught...($1)"
        exit "$1"
    fi
}

cleanup () {
  echo "No cleanup to do"
}

##
# test code goes here:
##
bash compiler.sh