#!/usr/bin/env bash
#
# Upload the portrait DAT subset to a private GHCR package, for CI to build from.
#
# The renderer image needs the retail DATs, and the workstation is the only
# place they exist. This is the one step that has to run here. It needs no
# Docker: the subset goes up as a plain OCI artifact through oras, so nothing
# is built and no container runs on this machine.
#
#   GHCR_TOKEN=<classic PAT with write:packages> \
#       ./push_corpus.sh --vellichor ~/Code/Godot/Vellichor
#
# Re-run it only when check_corpus.py fails in the renderer workflow, which
# means the model tables now name files the uploaded subset does not hold.
#
# The package carries retail game data. It must stay PRIVATE. A package pushed
# with a personal token starts private; never change that, and never link it
# to a repository, because a linked package can inherit a public repository's
# visibility.
#
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VELLICHOR=""
REF="ghcr.io/jasonpulse/ffxi-portrait-dats"
USER_NAME="${GHCR_USER:-JasonPulse}"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --vellichor) VELLICHOR="$2"; shift 2 ;;
        --ref)       REF="$2"; shift 2 ;;
        *) echo "unknown argument: $1" >&2; exit 1 ;;
    esac
done

[[ -n "$VELLICHOR" ]] || { echo "--vellichor is required" >&2; exit 1; }
[[ -n "${GHCR_TOKEN:-}" ]] || { echo "GHCR_TOKEN is required" >&2; exit 1; }
command -v oras >/dev/null || { echo "oras not found (brew install oras)" >&2; exit 1; }

STAGE="$(mktemp -d -t portrait-corpus-XXXXXX)"
trap 'rm -rf "$STAGE"' EXIT

echo '== extracting the DAT subset'
python3 "$HERE/extract_corpus.py" --vellichor "$VELLICHOR" --out "$STAGE/corpus"
python3 "$HERE/check_corpus.py" --vellichor "$VELLICHOR" --corpus "$STAGE/corpus" --record-absent

echo '== packing'
tar -C "$STAGE" -cf - corpus | zstd -q -T0 -19 -o "$STAGE/portrait-corpus.tar.zst"
du -h "$STAGE/portrait-corpus.tar.zst" | sed 's/^/   /'

TAG="$(date -u +%Y%m%d)"
echo "== pushing $REF:$TAG"
printf '%s' "$GHCR_TOKEN" | oras login ghcr.io -u "$USER_NAME" --password-stdin
(cd "$STAGE" && oras push "$REF:$TAG,latest" \
    --artifact-type application/vnd.xiherald.portrait-corpus \
    portrait-corpus.tar.zst:application/zstd)

echo "done: $REF:$TAG"
echo "This is game data. Check the package is private:"
echo "  https://github.com/users/$USER_NAME/packages/container/package/$(basename "$REF")"
