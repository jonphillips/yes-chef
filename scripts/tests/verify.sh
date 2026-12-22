#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
fixture="$(mktemp -d)"
trap 'rm -rf "$fixture"' EXIT
cd "$fixture"
git init -q
git config user.name Fixture
git config user.email fixture@example.com
mkdir -p scripts YesChefMCP YesChefPackage/Sources YesChefApp YesChefAppTests
cp "$root/scripts/verify" scripts/
echo base > base
git add .
git commit -qm base
git update-ref refs/remotes/origin/main HEAD
check() {
  actual="$(scripts/verify "$@")"
  if [[ "$actual" != "$expected" ]]; then
    printf 'expected:\n%s\nactual:\n%s\n' "$expected" "$actual" >&2
    exit 1
  fi
}
drift='scripts/check-drift.sh'
build='scripts/xcodebuild-summary.sh -scheme YesChef -destination generic/platform=iOS -skipMacroValidation CODE_SIGNING_ALLOWED=NO build'
tests='scripts/app-tests'
expected="$drift"
echo docs > notes.md
check --list
rm notes.md
echo mcp > YesChefMCP/file
check --list
rm YesChefMCP/file
echo original > YesChefPackage/Sources/file
git add YesChefPackage/Sources/file
git commit -qm package
git update-ref refs/remotes/origin/main HEAD
echo package > YesChefPackage/Sources/file
expected="$drift"$'\n'"$build"
check --list
git restore YesChefPackage/Sources/file
echo app > YesChefApp/file
expected="$drift"$'\n'"$build"$'\n'"$tests"
check --list
rm YesChefApp/file
echo app > 'YesChefApp/Step "One".swift'
check --list
rm 'YesChefApp/Step "One".swift'
if scripts/verify --list does-not-exist > /dev/null 2>&1; then
  echo 'verify accepted an invalid base' >&2; exit 1
fi
echo test > YesChefAppTests/file
expected="$drift"$'\n'"$tests"
check --list
rm YesChefAppTests/file
echo project > project.yml
expected="$drift"$'\n'"$build"$'\n'"$tests"
check --list
rm project.yml
check --full --list
printf 'verify fixtures passed\n'
