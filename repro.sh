#!/usr/bin/env bash
# Runs an app's iOS codegen, react-native@nightly unless an argument names another version, in a new app whose one
# dependency is ReproducerApp/included-library: a library whose codegenConfig sets includesGeneratedCode: true and whose
# jsSrcsDir holds no file named Native... or ...NativeComponent.
# Exits 1 while the app's codegen reads the library's jsSrcsDir (it prints "Processing IncludedLibrarySpec", and the
# "No modules to process" error after it), 0 once it leaves the library alone, and 2 when a step fails.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
library="${here}/ReproducerApp/included-library"
work=$(mktemp -d)
trap 'rm -rf "${work}"' EXIT
step() { echo "== $*"; }
finish() { echo "SUMMARY: $2"; exit "$1"; }
fail() { echo "step failed: $*"; finish 2 "the reproduction stopped: $*"; }

step "toolchain"
node --version || fail "node"
npm --version || fail "npm"

release=${1:-nightly}
step "new app with react-native@${release} and ./included-library"
cd "${work}" || fail "cd"
cp -r "${library}" included-library || fail "copy the library"
npm init -y > /dev/null || fail "npm init"
npm install --silent --no-audit --no-fund "react-native@${release}" ./included-library > install.log 2>&1 || {
  tail -n 20 install.log
  fail "npm install"
}
version=$(node -p "require('react-native/package.json').version") || fail "read react-native's version"
echo "react-native ${version}"
node -p "JSON.stringify(require('included-library/package.json').codegenConfig)" || fail "read the library's codegenConfig"
ls included-library/src || fail "list the library's jsSrcsDir"

step "environment"
npx --yes @react-native-community/cli info || echo "@react-native-community/cli info did not run"

# The app's ios folder is the output path pod install passes.
mkdir -p ios || fail "create the ios folder"
step "node node_modules/react-native/scripts/generate-codegen-artifacts.js -p . -t ios -o ios"
node node_modules/react-native/scripts/generate-codegen-artifacts.js -p . -t ios -o ios > codegen.log 2>&1
status=$?
# The codegen colours its [Codegen] tag; the log is read without the colour codes.
sed -e 's/\x1b\[[0-9;]*m//g' codegen.log > codegen.txt || fail "strip the log's colour codes"
cat codegen.txt
echo "exit ${status}"
[[ "${status}" == 0 ]] || fail "the codegen exited ${status}"
grep -q '^\[Codegen\] Done\.$' codegen.txt || fail "the codegen printed no Done."
grep -q '^\[Codegen\] Found included-library$' codegen.txt || fail "the codegen did not find included-library"
generated=$(find ios -path '*IncludedLibrarySpec*' | head -n 1)
[[ -z "${generated}" ]] || fail "the codegen generated the library's code: ${generated}"
echo "generated for IncludedLibrarySpec: nothing"

# The lines the codegen printed for the library: from its Processing line to the next library's or the end of the
# schema stage.
block=$(awk '/^\[Codegen\] Processing IncludedLibrarySpec$/ {inside = 1; print; next}
  inside && /^\[Codegen\] (Processing |Generating |Done\.)/ {exit} inside {print}' codegen.txt)
if grep -q 'No modules to process in combine-js-to-schema-cli' <<< "${block}"; then
  finish 1 "react-native ${version}'s app codegen reads the jsSrcsDir of a library that sets includesGeneratedCode: true, and prints No modules to process for it"
fi
if [[ -n "${block}" ]]; then
  finish 1 "react-native ${version}'s app codegen reads the jsSrcsDir of a library that sets includesGeneratedCode: true"
fi
finish 0 "react-native ${version}'s app codegen leaves a library that sets includesGeneratedCode: true unread"
