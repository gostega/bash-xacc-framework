#!/bin/bash
# __________________________compiler.sh:21c41c2____________________________________
# ____________ NOTE: THIS FILE IS A COMBINATION OF SEVERAL OTHER SCRIPTS ___________
# __________ SEE THE FOOTNOTE AT THE END FOR A FULL LIST OF INCLUDED FILES _________
COMPILED_VERSION=2.9.0

##
# This file is ./packagelock and gets dot sourced by main.sh, compile.env and deploy.sh
##
# The name of the project. Used by both compile.sh and deploy.sh
PROJECT_NAME="compiler"
# The versions of any libraries we use:


#!/bin/bash

##
# This file is imported into the main script when running
# It will also be included in the compile list.
##

##
# Help text
##
__usage="
Your usage info here
"

#!/bin/bash
# shellcheck disable=SC2034

##
# DESCRIPTION
#   Compiles all the separate scripts into one, for easier deployment and running on other PCs
# VERSION
#   See $__version if this is the release script, or $version or ./version if this is the repo main.sh
# USAGE
#   See $__usage if this is the release script, or ./usage if this is main.sh in the bash_compiler repo.
#   See also README.md at https://gitlab.com/Gostega/bash_compiler.git
##

# compile.sh version
# version="${PROJECT_VERSION:-"2.9.0"}" # the version of this

###########################################
#  P R E P   V A L U E S
###########################################
# import values from packagelock for local project
[[ -f ./packagelock ]] && . ./packagelock || 1>&2 echo "$0: ./packagelock not found. Resorting to defaults hardcoded in $0"
# import preferences from local ./compile.env
# shellcheck source=/dev/null # (SC1091)
source "${1:-"./compile.env"}"
# set version (if we're in the development repo, this will be in ./version)
# if this is the compiled script, the compiler will have put COMPILED_VERSION at the top
__version=${COMPILED_VERSION:-$(cat ./version && 1>&2 echo "from ./version")}

##
# We check for PROJECT_VERSION first because it can sometimes be set in ./packagelock instead of ./version
# -n is equivalent to ! -z i.e. not empty
[[ -n ${PROJECT_VERSION} ]] && version_of_target_for_compiling=${PROJECT_VERSION} || version_of_target_for_compiling=$(cat ./version > /dev/null || echo "version not found!")

hash=$(git rev-parse --short HEAD)

# Generate compiled filename
version_suffix="" # off by default
if [[ "${ENV_NAME_WITH_VERSION^^}" == "TRUE" ]]; then
    version_suffix="_$version_of_target_for_compiling"
fi
endfilename=${compilename:-"${PROJECT_NAME}$version_suffix.sh"} # endfilename gets referenced down below. Checking compilename is to allow override on the CLI or in compile.env


###########################################
#  C O M B I N E   F I L E S
###########################################
# echo header
echo "#!/bin/bash" > "$endfilename"
{ echo "# __________________________${endfilename}:${hash:-""}____________________________________";
echo "# ____________ NOTE: THIS FILE IS A COMBINATION OF SEVERAL OTHER SCRIPTS ___________";
echo "# __________ SEE THE FOOTNOTE AT THE END FOR A FULL LIST OF INCLUDED FILES _________";
echo "COMPILED_VERSION=$(cat ./version)"
echo ""; } >> "$endfilename"

# colours
blue="\e[0;94m"
yellow="\e[0;33m"
green="\e[0;92m"
red="\e[0;91m"
resetcolour="\e[0m"

# echo scripts
EXIT_CODE=0
# shellcheck disable=SC2154,SC1083
for file in $file_{1..10}; do
    [[ -f $file ]] && { cat "$file" >> "$endfilename" && files="$files# ✅ $file\n"; } || { files="$files# ❌ $file << NOT FOUND! Check filename\n"; EXIT_CODE=1; }
    echo -e "\n" >> "$endfilename"
done
files="$files#  └─>> ${green}$endfilename${resetcolour}"
echo "# _____________________________${endfilename}_______________________________________" >> "$endfilename"
echo -e "$files" | tee -a "$endfilename"
echo "# $endfilename v$(cat ./version || echo "Please create ./version in the local folder!") commit $hash compiled by $0 v${__version:-$(cat ./version || echo "Something's wrong!!")}" | tee -a "$endfilename"

# set executable because that's what people expect mostly
chmod u+x "$endfilename"

exit $EXIT_CODE

# _____________________________compiler.sh_______________________________________
# ✅ packagelock
# ✅ usage
# ✅ main.sh
# └─>> [0;92mcompiler.sh[0m
# compiler.sh v2.9.0 commit 21c41c2 compiled by main.sh v2.9.0
