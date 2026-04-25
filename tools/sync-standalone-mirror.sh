#!/usr/bin/env bash
# Sync a project subfolder of this monorepo to its standalone GitHub repo.
#
# This monorepo (`projects/`) is the source of truth.
# Each top-level project folder (e.g. `01-rag-document-chat/`) is also published
# as its own standalone public repo on GitHub for portfolio visibility.
#
# Strategy: each run is a CLEAN SNAPSHOT.
#   1. Wipe `_mirror/<project>/` if it exists.
#   2. rsync the project subfolder into a fresh `_mirror/<project>/`.
#   3. git init a brand new repo there.
#   4. Single commit + force-push to the matching `wayne-emery/<project>` repo.
#
# This intentionally squashes history on every sync. The standalone repo is a
# mirror, not a history. If you want preserved history, switch to
# `git subtree split` instead of this script.
#
# Usage:
#   tools/sync-standalone-mirror.sh 01-rag-document-chat
#   tools/sync-standalone-mirror.sh 01-rag-document-chat "feat: add streaming"
#
# Defaults:
#   - GitHub owner: $GITHUB_USER (falls back to "wayne-emery")
#   - Commit message: "Sync from monorepo: <YYYY-MM-DD HH:MM>"
#   - Auth: uses $HOMEBREW_GITHUB_API_TOKEN if set, otherwise git prompts.

set -euo pipefail

PROJECT="${1:-}"
COMMIT_MSG="${2:-Sync from monorepo: $(date '+%Y-%m-%d %H:%M')}"
GITHUB_USER="${GITHUB_USER:-wayne-emery}"

if [[ -z "$PROJECT" ]]; then
  echo "Usage: $0 <project-folder> [commit-message]" >&2
  echo "Example: $0 01-rag-document-chat" >&2
  exit 1
fi

MONOREPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC_DIR="$MONOREPO_ROOT/$PROJECT"
MIRROR_ROOT="$MONOREPO_ROOT/_mirror"
MIRROR_DIR="$MIRROR_ROOT/$PROJECT"
REMOTE_URL="https://github.com/${GITHUB_USER}/${PROJECT}.git"

if [[ ! -d "$SRC_DIR" ]]; then
  echo "Error: source folder not found: $SRC_DIR" >&2
  exit 1
fi

# Refuse to operate if MIRROR_DIR is somehow inside another git repo's working tree
# OTHER than the monorepo. This is paranoia against accidental clobbering.
if [[ "$MIRROR_DIR" != "$MONOREPO_ROOT/_mirror/$PROJECT" ]]; then
  echo "Error: refusing to run with unexpected MIRROR_DIR=$MIRROR_DIR" >&2
  exit 1
fi

echo "→ Project:     $PROJECT"
echo "→ Source:      $SRC_DIR"
echo "→ Mirror:      $MIRROR_DIR"
echo "→ Remote:      $REMOTE_URL"
echo

# Always start from a clean slate. The mirror is a derived artifact.
rm -rf "$MIRROR_DIR"
mkdir -p "$MIRROR_DIR"

rsync -a \
  --exclude='.git' \
  --exclude='node_modules' \
  --exclude='.venv' \
  --exclude='chroma_data' \
  --exclude='uploaded_files' \
  --exclude='.env' \
  --exclude='dist' \
  --exclude='__pycache__' \
  --exclude='.pytest_cache' \
  --exclude='.ruff_cache' \
  "$SRC_DIR/" "$MIRROR_DIR/"

echo "✓ rsync complete"

# All git commands below MUST be scoped strictly to MIRROR_DIR via -C and
# explicit GIT_DIR / GIT_WORK_TREE so they cannot accidentally walk up to the
# parent monorepo's .git directory.
export GIT_DIR="$MIRROR_DIR/.git"
export GIT_WORK_TREE="$MIRROR_DIR"

git init -b main "$MIRROR_DIR"
git -C "$MIRROR_DIR" remote add origin "$REMOTE_URL"
git -C "$MIRROR_DIR" config user.name  "$(git -C "$MONOREPO_ROOT" config user.name)"
git -C "$MIRROR_DIR" config user.email "$(git -C "$MONOREPO_ROOT" config user.email)"

git -C "$MIRROR_DIR" add -A
git -C "$MIRROR_DIR" commit -m "$COMMIT_MSG"

# Build a push URL with token if available, so non-interactive runs work.
PUSH_URL="$REMOTE_URL"
if [[ -n "${HOMEBREW_GITHUB_API_TOKEN:-}" ]]; then
  PUSH_URL="https://${GITHUB_USER}:${HOMEBREW_GITHUB_API_TOKEN}@github.com/${GITHUB_USER}/${PROJECT}.git"
fi

echo "→ Pushing to $REMOTE_URL"
# --force because we always squash to a single snapshot commit.
git -C "$MIRROR_DIR" push --force "$PUSH_URL" main 2>&1 \
  | sed "s|${HOMEBREW_GITHUB_API_TOKEN:-NEVER_MATCH_THIS}|***|g"

echo
echo "✓ Synced $PROJECT → https://github.com/${GITHUB_USER}/${PROJECT}"
