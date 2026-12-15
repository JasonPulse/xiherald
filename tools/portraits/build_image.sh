#!/usr/bin/env bash
#
# Build the portrait renderer image on the workstation.
#
# CI builds this image (.github/workflows/renderer.yml). This script is the
# same build on a workstation, for testing a renderer change before pushing it.
# The image holds no game data; the DATs are cloned in at run time.
#
#   ./build_image.sh --vellichor ~/Code/Godot/Vellichor          # compile check
#   ./build_image.sh --vellichor ~/Code/Godot/Vellichor --push   # needs a ghcr.io login
#
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VELLICHOR=""
TAG="ghcr.io/jasonpulse/vellichor-renderer:latest"
# Both, because the cluster is mixed. One amd64 node among three arm64 ones
# meant an arm64-only image died with "exec format error" roughly a quarter of
# the time, and backoffLimit retried it onto an arm64 node so the CronJob still
# reported Complete. A single-arch image fails silently here.
PLATFORM="linux/amd64,linux/arm64"
PUSH=0
BUILDER="${BUILDER:-mybuilder}"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --vellichor) VELLICHOR="$2"; shift 2 ;;
        --tag)       TAG="$2"; shift 2 ;;
        --platform)  PLATFORM="$2"; shift 2 ;;
        --push)      PUSH=1; shift ;;
        *) echo "unknown argument: $1" >&2; exit 1 ;;
    esac
done

[[ -n "$VELLICHOR" ]] || { echo "--vellichor is required" >&2; exit 1; }
[[ -d "$VELLICHOR" ]] || { echo "no such directory: $VELLICHOR" >&2; exit 1; }

STAGE="$(mktemp -d -t vellichor-renderer-XXXXXX)"
trap 'rm -rf "$STAGE"' EXIT
echo "staging in $STAGE"

echo '== staging the Vellichor project'
# Everything except the full corpus, build output and editor scratch. Copying
# the 10 GiB corpus into the build context would defeat the whole point.
rsync -a --quiet \
    --exclude 'corpus/' --exclude '.godot/' --exclude 'bin/' --exclude 'obj/' \
    --exclude '.git/' --exclude 'export/' \
    "$VELLICHOR"/ "$STAGE/vellichor/"

cp "$HERE/render_portraits.py" "$HERE/entrypoint.sh" "$HERE/Dockerfile" "$STAGE/"

# Content-derived version; see renderer_version.sh for why.
RENDERER_VERSION="$("$HERE/renderer_version.sh" "$STAGE")"
echo "   renderer version: $RENDERER_VERSION"

echo "== building $TAG for $PLATFORM"
du -sh "$STAGE" | sed 's/^/   context: /'

args=(buildx build --builder "$BUILDER" --platform "$PLATFORM"
      --provenance=false --build-arg "RENDERER_VERSION=$RENDERER_VERSION"
      -t "$TAG" "$STAGE")
if [[ "$PUSH" == 1 ]]; then
    args+=(--push)
elif [[ "$PLATFORM" == *,* ]]; then
    # A multi-platform result is a manifest list, which the local image store
    # cannot hold. Building without --push can only check that it compiles.
    args+=(--output type=cacheonly)
    echo '   multi-platform build without --push: checking it compiles only'
else
    args+=(--load)
fi

docker "${args[@]}"
echo "done: $TAG"
