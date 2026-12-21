#!/bin/bash

##
# DESCRIPTION:
#   Simple framework for running tests.
# VERSION:
#   2.2.0
# USAGE:
#   Single test:
#     bash run-tests.sh tests/ping/linux-workstations.sh
#   Quick tests only, or all tests (defaults to quick without any argument)
#     bash run-tests.sh [quick|all]
#   Single test with args for that test:
#     bash run-tests.sh "tests/ping/windows.sh server1,server2"
#   Multiple specific tests with args for one of them:
#     bash run-tests.sh "tests/ping/windows.sh server1,server2" tests/run-playbook-in-docker/test_ansible-command.sh
##

# set -e causes issues, we don't (usually) want the parent run-tests.sh to exit on any child errors
# but it should probably be turned on in the child tests.
set -o pipefail

########################
# Update this section: #
########################
# set the default group (that runs if no arg is passed to run_tests.sh)
default_test_set="all"

# for tests that take a long time to complete
# (one array member per file: a quoted "tests/*" would arrive as ONE entry, and bash would run
# the first file with the others as its arguments)
tests_long=(
  tests/test_*.sh
)
# quick ones
tests_quick=(
)

tests_all=("${tests_quick[@]}" "${tests_long[@]}")
num_total=${#tests_all[@]}
##################################################################
# -------------------------------------------------------------- #
# no need to touch anything below this line (unless you want to) #
# -------------------------------------------------------------- #
blue="\e[0;94m"
green="\e[0;92m"
red="\e[0;91m"
resetcolour="\e[0m"
purple="\e[0;35m"
##
# Trap errors and termination signals and cleanup
##
trap 'catch_err $? $LINENO' ERR
trap 'catch_ctrl_c $? $LINENO' SIGINT

filename_for_cleanup=notcurrentlyused.bin
catch_ctrl_c () {
  echo -e "\nCaught CTRL+C. Running cleanup..."
  cleanup # run the cleanup () function
  echo "Exiting..."
  exit 0
}

# this function is triggered every time an (unhandled) error occurs
# a handled error is something like "cd ./doesntexist || echo "failed to cd to folder"
catch_err () {
    if [ "$1" != "0" ]; then
        echo "$0: Caught ERR. Return code $1"
        if [[ "$HARD_FAIL" == "true" ]]; then
          # exit immediately
          echo "$0: HARD_FAIL is on, therefore exiting on first encountered error ($1)"
          echo "$0: running cleanup" && cleanup
          exit "$1"
        else
          # set EXIT_CODE so that the end code knows a test failed
          EXIT_CODE=$1
          # increment the fail counter and carry on
          (( num_fails ++ ))
        fi
    fi
}

catch_exit () {
  echo -e "\n$0: Running cleanup..."
  cleanup # run the cleanup () function
  echo "$0: Exiting..."
}

cleanup () {
  # cleanup any temp files, if exist
  if [[ -f $filename_for_cleanup ]]; then
    echo -e "\nCleaning up $filename_for_cleanup"
    rm $filename_for_cleanup
  fi
}

##
# Run the test files we're interested in
##
num_fails=0
num_skipped=0
EXIT_CODE=0
SKIP_CODE=77 # a test exits with this when it can't run here (e.g. no docker); counted as skipped, not passed

# check if we've received a list of tests on the CLI
if [[ "$1" ]]; then
  if [[ "$1" == "all" ]]; then
    tests=("${tests_all[@]}")
  elif [[ "$1" == "quick" ]]; then
    tests=("${tests_quick[@]}")
  else
    # if not 'quick' or 'all', assume $1 is list of tests
    tests=("$@")
  fi
else
  # do only quick tests by default
  suffix="${default_test_set:-quick}"
  varname="tests_${suffix}[@]"

  tests=("${!varname}")
fi

num_tests=${#tests[@]}
colour=${green} && [[ $num_tests -eq $num_total ]] || colour=${purple}
echo -e "${blue}$0: Running ${green}$num_tests of ${colour}$num_total ${blue}available tests."
for test in "${tests[@]}"; do
    # shellcheck disable=SC2206
    test_array=($test) # mapfile -t test_array <<< "$test" # because shellcheck complains about test_array=($test) https://github.com/koalaman/shellcheck/wiki/SC2206
    if [[ -f ${test_array[0]} ]]; then
      echo -e "${blue}$0: Running $test${resetcolour}"
      # shellcheck disable=SC2086 # I want it to split up the commands in this case, because some test files take an argument.
      if bash $test; then
        :
      else
        rc=$?
        if [[ $rc -eq $SKIP_CODE ]]; then
          echo -e "${purple}$0: skipped $test${resetcolour}"
          (( ++num_skipped ))
        else
          echo -e "${red}$0: failed $test (exit $rc)${resetcolour}"
          (( ++num_fails ))
          EXIT_CODE=$rc
        fi
      fi
    else
      echo -e "${blue}$0:${resetcolour} ${red}file not found:${resetcolour} ${test_array[0]}"
      ((num_fails++))
      EXIT_CODE=44
    fi
done

# printout summary of results
if [[ $EXIT_CODE != 0 ]]; then
  echo -e "${red}$0: $num_fails of $num_tests tests failed.${resetcolour}"
  exit $EXIT_CODE
else
  not_selected=$((num_total - num_tests))
  passed=$((num_tests - num_skipped))
  echo -e "${blue}$0:${green} $passed of $num_tests passed $([[ $num_skipped -eq 0 && $not_selected -eq 0 ]] || echo "${purple}")($num_skipped skipped, $not_selected not selected).${resetcolour}"
  exit 0
fi