#!/bin/bash
# Prints the version that a release commit asks for.
# Usage: scripts/next-version.sh "<commit message>"
#
# "release 2.0.0" names the version. "release" alone counts on from the newest
# version tag: a new feature ("feat: …") since then raises the second number,
# anything else the third.
set -euo pipefail
cd "$(dirname "$0")/.."

fail() {
    echo "$1" >&2
    exit 1
}

subject=${1%%$'\n'*}
last=$(git for-each-ref --count=1 --sort=-v:refname --format='%(refname:short)' 'refs/tags/v[0-9]*')

if [[ "$subject" =~ ^release\ ([0-9]+\.[0-9]+\.[0-9]+)$ ]]; then
    version=${BASH_REMATCH[1]}
    newest=$(printf '%s\n' "${last#v}" "$version" | sort -V | tail -1)
    if [[ "v$version" == "$last" || "$newest" != "$version" ]]; then
        fail "$version is not newer than the last release, ${last#v}."
    fi
elif [[ "$subject" != release ]]; then
    fail "Write the commit message as \"release\" or \"release 2.0.0\"."
elif [[ -z "$last" ]]; then
    version=1.0.0
# The tag is on the commit after the release commit, so when a release runs
# again, its commit is already part of the tag.
elif git merge-base --is-ancestor HEAD "$last" || git diff --quiet "$last" HEAD; then
    fail "Nothing has changed since the last release, ${last#v}."
else
    IFS=. read -r major minor patch <<< "${last#v}"
    subjects=$(git log --format=%s "$last..HEAD")
    if grep -qE '^feat(\([^)]*\))?!?:' <<< "$subjects"; then
        version=$major.$((minor + 1)).0
    else
        version=$major.$minor.$((patch + 1))
    fi
fi
echo "$version"
