#!/bin/bash
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.
#
# Merges the latest mozilla-mobile/firefox-ios main into the current branch.
#
# Usage: scripts/totus/sync-upstream.sh [upstream-ref]
#   upstream-ref defaults to "main".
#
# After the merge, check every file listed in docs/totus/UPSTREAM-PATCHES.md.

set -euo pipefail

UPSTREAM_URL="https://github.com/mozilla-mobile/firefox-ios.git"
REF="${1:-main}"

cd "$(git rev-parse --show-toplevel)"

if ! git remote get-url upstream >/dev/null 2>&1; then
    git remote add upstream "$UPSTREAM_URL"
    git config remote.upstream.tagOpt --no-tags
fi

if [ -n "$(git status --porcelain)" ]; then
    echo "Working tree is not clean; commit or stash first." >&2
    exit 1
fi

git fetch upstream "$REF"
echo "Merging upstream/$REF ($(git rev-parse --short "upstream/$REF")) into $(git branch --show-current)"
git merge --no-ff --no-edit "upstream/$REF" || {
    echo "Merge has conflicts. Resolve them, then run 'git commit'." >&2
    exit 1
}
