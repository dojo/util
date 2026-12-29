#!/usr/bin/env bash
set -euo pipefail

# Script to generate GitHub releases and release notes for all the historical release tags in Github (0.9.0 - 1.17.3).
# See https://github.com/dojo/dojo/releases, https://github.com/dojo/dijit/releases,
# and https://github.com/dojo/dojox/releases.
#
# Intentionally skips betas and RCs so that (for example) the changelog for 1.17.3 includes all changes since 1.17.2,
# and not just the changes since 1.17.3rc.
#
# It could be used to generate releases / release notes for future releases too, although AI would probably
# do a better job of summarizing the main fixes/enhancements of each release.  This could be a good starting
# point though.
#
# Usage: ./generate-github-releases.sh <directory>
# Example: ./generate-github-releases.sh dijit
#          ./generate-github-releases.sh ../dojox
#          DRY_RUN=1 ./generate-github-releases.sh dojo

if [ $# -lt 1 ]; then
    echo "Usage: $0 <path-to-repo-directory>"
    echo "Example: $0 dijit"
    echo "         $0 ../dojo"
    echo "         $0 /path/to/dojox"
    exit 1
fi

TARGET_DIR="$1"

if [ ! -d "$TARGET_DIR" ]; then
    echo "Error: Directory '$TARGET_DIR' does not exist."
    exit 1
fi

if [ ! -d "$TARGET_DIR/.git" ]; then
    echo "Error: Directory '$TARGET_DIR' is not a git repository."
    exit 1
fi

# Change into target repository directory
cd "$TARGET_DIR"
REPO_DIR_NAME=$(basename "$(pwd)")
echo "=== Processing repository in '$TARGET_DIR' (${REPO_DIR_NAME}) ==="

DRY_RUN="${DRY_RUN:-0}"
UPDATE_EXISTING="${UPDATE_EXISTING:-0}"  # Set to 1 to overwrite/update existing release notes
MAX_COMMITS=200                          # Max commits to list inline
MAX_CHARS=100000                         # GitHub max is 125,000

# Determine GitHub owner/repo (e.g. dojo/dijit, dojo/dojox)
GITHUB_REPO=$(gh repo view --json nameWithOwner --jq .nameWithOwner 2>/dev/null || true)
if [ -z "$GITHUB_REPO" ]; then
    # Fallback to parsing git remote origin
    REMOTE_URL=$(git remote get-url origin 2>/dev/null || echo "dojo/${REPO_DIR_NAME}")
    GITHUB_REPO=$(echo "$REMOTE_URL" | sed -E 's/.*github\.com[:\/](.+)\.git$/\1/')
fi
echo "GitHub Repository: ${GITHUB_REPO}"

git fetch --tags
EXISTING_RELEASES=$(gh release list --limit 1000 --json tagName --jq '.[].tagName' 2>/dev/null || true)

PREV_TAG=""

# Sort all standard SemVer tags (e.g., 0.9.0 -> 1.0.0 -> 1.0.1 -> ... -> 1.17.3)
git tag -l | grep -E '^[0-9]+\.[0-9]+\.[0-9]+$' | sort -V | while read -r TAG; do
    [[ -z "$TAG" ]] && continue

    EXISTS=0
    if echo "$EXISTING_RELEASES" | grep -qx "$TAG"; then
        EXISTS=1
        if [[ "$UPDATE_EXISTING" != "1" ]]; then
            PREV_TAG="$TAG"
            continue
        fi
    fi

    # Build release notes against the immediate SemVer predecessor
    if [[ -z "$PREV_TAG" ]]; then
        TOTAL_COMMITS=$(git rev-list --count "$TAG")
        COMMITS=$(git log "$TAG" -n "$MAX_COMMITS" --no-merges --invert-grep --grep="to create a tag for" --pretty=format:"* %s (%h by %an)")

        FOOTER=""
        if [ "$TOTAL_COMMITS" -gt "$MAX_COMMITS" ]; then
            REMAINING=$(( TOTAL_COMMITS - MAX_COMMITS ))
            FOOTER="
*... and ${REMAINING} more commits.*"
        fi

        NOTES=$(cat <<EOF
## Initial Release ${TAG}

### Commits (${TOTAL_COMMITS} total)
${COMMITS}${FOOTER}
EOF
)
    else
        TOTAL_COMMITS=$(git rev-list --count "${PREV_TAG}..${TAG}")
        COMMITS=$(git log "${PREV_TAG}..${TAG}" --no-merges --invert-grep --grep="to create a tag for" --pretty=format:"* %s (%h by %an)")

        FOOTER=""
        if [ "$TOTAL_COMMITS" -gt "$MAX_COMMITS" ]; then
            REMAINING=$(( TOTAL_COMMITS - MAX_COMMITS ))
            FOOTER="
*... and ${REMAINING} more commits.*"
        fi

        NOTES=$(cat <<EOF
## What's Changed in ${TAG}

### Commits (${TOTAL_COMMITS} total)
${COMMITS}${FOOTER}

**Full Changelog**: https://github.com/${GITHUB_REPO}/compare/${PREV_TAG}...${TAG}
EOF
)
    fi

    # Hard safety truncation if notes exceed character budget
    if [ "${#NOTES}" -gt "$MAX_CHARS" ]; then
        NOTES="${NOTES:0:$MAX_CHARS}

*(Notes truncated due to character limit. See Full Changelog link above)*"
    fi

    if [[ "$EXISTS" == "1" ]]; then
        echo "Updating existing release for $TAG (diff against ${PREV_TAG:-initial}, ${TOTAL_COMMITS} commits)..."
        if [[ "$DRY_RUN" == "1" ]]; then
            echo "[DRY RUN] gh release edit \"$TAG\" --notes ..."
        else
            gh release edit "$TAG" --notes "$NOTES"
            sleep 0.5
        fi
    else
        echo "Creating release for $TAG (diff against ${PREV_TAG:-initial}, ${TOTAL_COMMITS} commits)..."
        if [[ "$DRY_RUN" == "1" ]]; then
            echo "[DRY RUN] gh release create \"$TAG\" --title \"$TAG\" --notes ..."
        else
            gh release create "$TAG" --title "$TAG" --notes "$NOTES"
            sleep 0.5
        fi
    fi

    PREV_TAG="$TAG"
done

echo "Done with ${GITHUB_REPO}!"
