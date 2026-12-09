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
# Files Totus deleted on purpose (scripts/totus/upstream-removed.txt) stay deleted: conflicts on them are resolved
# automatically, and files upstream adds back are removed again. Conflicts on data Totus downloads again with a
# script (scripts/totus/upstream-regenerated.txt, the block lists) take upstream's version.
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
if ! git merge --no-ff --no-edit "upstream/$REF"; then
    # Upstream changed files Totus deleted on purpose (scripts/totus/upstream-removed.txt): delete them again.
    # Conflicting block lists (scripts/totus/upstream-regenerated.txt) take upstream's version.
    if python3 scripts/totus/upstream_removed.py resolve; then
        git commit -q --no-edit
        echo "Merged; the only conflicts were files Totus removes or downloads again."
    else
        echo "Resolve the conflicts listed above, then run 'git commit' and this script's clean-up:" >&2
        echo "  python3 scripts/totus/upstream_removed.py clean" >&2
        exit 1
    fi
fi

# Upstream may add a removed file back, or a new workflow (which would run Mozilla's jobs in this repository).
python3 scripts/totus/upstream_removed.py clean
if [ -n "$(git diff --cached --name-only)" ]; then
    git commit -q -m "Remove upstream files that Totus does not keep"
fi

echo "Next: run scripts/totus/mirror_rust_components.py all if MozillaRustComponents/Package.swift changed."
echo "Before the next release: run the \"Totus update block lists\" workflow (scripts/totus/update_block_lists.py)."
echo "Re-check the test lists on the new upstream base:"
echo "  gh workflow run totus-baseline.yml -f ref=$(git rev-parse "upstream/$REF") -f tests=\"\$(python3 scripts/totus/ci/test_lists.py names)\""
