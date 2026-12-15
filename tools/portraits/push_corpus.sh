#!/usr/bin/env bash
#
# Refresh the portrait DAT subset in its private repository.
#
# The renderer needs the retail DATs, and the workstation is the only place
# they exist. They live in JasonPulse/ffxi-portrait-dats, a PRIVATE repository
# that the renderer workflow and the nightly portrait job read through a
# read-only deploy key. This script is the one step that has to run here.
#
#   ./push_corpus.sh --vellichor ~/Code/Godot/Vellichor
#
# Re-run it only when check_corpus.py fails in the renderer workflow, which
# means the model tables now name files the repository does not hold. It
# pushes with your own GitHub SSH access, not the deploy key, which is
# read-only.
#
# The repository carries retail game data. It must stay PRIVATE.
#
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VELLICHOR=""
REPO="git@github.com:JasonPulse/ffxi-portrait-dats.git"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --vellichor) VELLICHOR="$2"; shift 2 ;;
        --repo)      REPO="$2"; shift 2 ;;
        *) echo "unknown argument: $1" >&2; exit 1 ;;
    esac
done

[[ -n "$VELLICHOR" ]] || { echo "--vellichor is required" >&2; exit 1; }

STAGE="$(mktemp -d -t portrait-corpus-XXXXXX)"
trap 'rm -rf "$STAGE"' EXIT

echo '== cloning the DAT repository'
git clone --quiet --depth 1 "$REPO" "$STAGE/repo"

echo '== extracting the DAT subset'
# extract_corpus.py skips files whose size already matches, so this only
# writes what the tables added or changed.
python3 "$HERE/extract_corpus.py" --vellichor "$VELLICHOR" --out "$STAGE/repo"
python3 "$HERE/check_corpus.py" --vellichor "$VELLICHOR" --corpus "$STAGE/repo" --record-absent

cd "$STAGE/repo"
git add -A
if git diff --cached --quiet; then
    echo "no change: the repository already covers the tables"
    exit 0
fi

rev="$(git -C "$VELLICHOR" rev-parse --short HEAD)"
git commit --quiet -m "Portrait DAT subset from Vellichor tables at $rev"
git push --quiet origin HEAD
echo "pushed $(git rev-parse --short HEAD)"
