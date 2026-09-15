#!/usr/bin/env bash
#
# Build the portrait renderer image on the workstation.
#
# This has to run here rather than in CI: the image needs the retail DAT
# archives, which are gitignored out of every repository by design.
#
# The result contains game data. Push it to a PRIVATE registry only.
#
#   docker login
#   ./build_image.sh --vellichor ~/Code/Godot/Vellichor --push
#
# The default tag is jasonpulse/vellichor-renderer:latest. That Docker Hub
# repository must be PRIVATE: the image carries retail game data.
#
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VELLICHOR=""
TAG="jasonpulse/vellichor-renderer:latest"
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

echo '== extracting the DAT subset'
python3 "$HERE/extract_corpus.py" --vellichor "$VELLICHOR" --out "$STAGE/corpus"

echo '== staging the Vellichor project'
# Everything except the full corpus, build output and editor scratch. Copying
# the 10 GiB corpus into the build context would defeat the whole point.
rsync -a --quiet \
    --exclude 'corpus/' --exclude '.godot/' --exclude 'bin/' --exclude 'obj/' \
    --exclude '.git/' --exclude 'export/' \
    "$VELLICHOR"/ "$STAGE/vellichor/"

cp "$HERE/render_portraits.py" "$HERE/entrypoint.sh" "$HERE/Dockerfile" "$STAGE/"

# A renderer version derived from content, not from git.
#
# Portraits are skipped when the appearance hash is unchanged, which is correct
# for gear but wrong for the renderer itself: improve the rendering and every
# character is skipped, so nobody ever sees the improvement. Baking a version
# into the image and folding it into the stored hash makes a renderer change
# invalidate all portraits automatically.
#
# It hashes file contents rather than a git SHA because the Vellichor tree is
# routinely dirty; a commit-based version would miss exactly the local fix
# being tested.
RENDERER_VERSION="$(
    {
        find "$STAGE/vellichor" -type f \
            \( -name '*.cs' -o -name '*.json' -o -name '*.csproj' -o -name 'project.godot' \) \
            -not -path '*/.godot/*' -print0 | sort -z | xargs -0 shasum -a 256
        shasum -a 256 "$HERE/render_portraits.py" "$HERE/entrypoint.sh"
    } | shasum -a 256 | cut -c1-12
)"
echo "   renderer version: $RENDERER_VERSION"

echo "== building $TAG for $PLATFORM"
du -sh "$STAGE" | sed 's/^/   context: /'

args=(buildx build --builder "$BUILDER" --platform "$PLATFORM"
      --provenance=false --build-arg "RENDERER_VERSION=$RENDERER_VERSION"
      -t "$TAG" "$STAGE")
if [[ "$PUSH" == 1 ]]; then
    args+=(--push)
    echo '   NOTE: this image contains retail game data. The target registry'
    echo '         must be private.'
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
