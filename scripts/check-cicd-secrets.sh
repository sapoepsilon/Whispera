#!/bin/bash
# Fails when the secret names the workflows read (${{ secrets.NAME }} in .github/workflows/) differ
# from the secrets table in docs/CICD_SETUP.md. Compares names only.
#
# Usage: scripts/check-cicd-secrets.sh   (from any directory inside the repo)
set -euo pipefail

cd "$(git rev-parse --show-toplevel)"

used=$(grep -ohE '\$\{\{ *secrets\.[A-Za-z0-9_]+' .github/workflows/*.yml \
    | sed -E 's/^.*secrets\.//' | grep -vx 'GITHUB_TOKEN' | sort -u)
# shellcheck disable=SC2016 # the backticks are literal Markdown
documented=$(grep -oE '^\| `[A-Z0-9_]+` \|' docs/CICD_SETUP.md \
    | sed -E 's/^\| `([A-Z0-9_]+)` \|/\1/' | sort -u)

missing=$(comm -23 <(printf '%s\n' "$used") <(printf '%s\n' "$documented"))
stale=$(comm -13 <(printf '%s\n' "$used") <(printf '%s\n' "$documented"))

if [ -n "$missing" ] || [ -n "$stale" ]; then
    [ -n "$missing" ] && printf 'Used by a workflow but not in docs/CICD_SETUP.md:\n%s\n' "$missing" >&2
    [ -n "$stale" ] && printf 'In docs/CICD_SETUP.md but no workflow uses it:\n%s\n' "$stale" >&2
    exit 1
fi
echo "CI secrets table matches the workflows ($(printf '%s\n' "$used" | wc -l | tr -d ' ') names)."
