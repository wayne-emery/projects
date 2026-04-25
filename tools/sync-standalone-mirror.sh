#!/usr/bin/env bash
# Sync a project subfolder of this monorepo to its standalone GitHub repo.
#
# This monorepo (`projects/`) is the source of truth.
# Each top-level project folder (e.g. `01-rag-document-chat/`) is also published
# as its own standalone public repo on GitHub for portfolio visibility.
#
# This script keeps the standalone mirror in sync with the canonical copy by:
#   1. rsync-ing the project subfolder into a scratch dir (`_mirror/<name>/`)
#   2. Initializing a git repo there on first run
#   3. Committing + force-pushing to the matching GitHub repo
#
# Usage:
#   tools/sync-standalone-mirror.sh 01-rag-document-chat
#   tools/sync-standalone-mirror.sh 01-rag-document-chat "feat: add streaming responses"
#
# Defaults:
#   - GitHub owner: $GITHUB_USER (falls back to "wayne-emery")
#   - Commit message: "Sync from monorepo: <YYYY-MM-DD HH:MM>"
#   - Auth: uses $HOMEBREW_GITHUB_API_TOKEN if HTTPS push needs auth
#
# The mirror history is intentionally squashed on each sync (--force-with-lease).
# This keeps the public repo clean and reflects the current state of the canonical
# copy. If you ever want preserved history, switch to `git subtree split`.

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

echo "→ Project:     $PROJECT"
echo "→ Source:      $SRC_DIR"
echo "→ Mirror:      $MIRROR_DIR"
echo "→ Remote:      $REMOTE_URL"
echo

mkdir -p "$MIRROR_DIR"

# Clean stale files in mirror so deletions in source propagate.
# --delete removes anything in MIRROR_DIR that doesn't exist in SRC_DIR.
# --filter='protect .git' keeps the mirror's own git history alive.
rsync -a --delete \
  --filter='protect /.git' \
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

cd "$MIRROR_DIR"

if [[ ! -d .git ]]; then
  echo "→ First-time setup: initializing git in mirror"
  git init -b main
  git remote add origin "$REMOTE_URL"
fi

# Ensure remote URL is correct (in case GITHUB_USER changed).
git remote set-url origin "$REMOTE_URL"

git add -A

if git diff --cached --quiet; then
  echo "✓ No changes to push"
  exit 0
fi

git commit -m "$COMMIT_MSG"

# Build a push URL with token if available, so non-interactive runs work.
PUSH_URL="$REMOTE_URL"
if [[ -n "${HOMEBREW_GITHUB_API_TOKEN:-}" ]]; then
  PUSH_URL="https://${GITHUB_USER}:${HOMEBREW_GITHUB_API_TOKEN}@github.com/${GITHUB_USER}/${PROJECT}.git"
fi

# --force-with-lease so we always reflect the canonical state.
# Safer than --force because it refuses to clobber unexpected remote changes.
echo "→ Pushing to $REMOTE_URL"
git push --force-with-lease "$PUSH_URL" main 2>&1 | sed "s|${HOMEBREW_GITHUB_API_TOKEN:-NEVER_MATCH_THIS}|***|g"

echo
echo "✓ Synced $PROJECT → https://github.com/${GITHUB_USER}/${PROJECT}"
