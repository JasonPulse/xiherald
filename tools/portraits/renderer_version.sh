#!/usr/bin/env bash
#
# Print the renderer version for a staged build context.
#
#   renderer_version.sh <stage dir holding vellichor/>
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
#
# build_image.sh and the GitHub workflow both call this, so a workstation build
# and a CI build of the same files agree on the version.
#
set -euo pipefail

STAGE="${1:?usage: renderer_version.sh <stage dir>}"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

{
    find "$STAGE/vellichor" -type f \
        \( -name '*.cs' -o -name '*.json' -o -name '*.csproj' -o -name 'project.godot' \) \
        -not -path '*/.godot/*' -print0 | sort -z | xargs -0 shasum -a 256 \
        | sed "s#  $STAGE/#  #"
    (cd "$HERE" && shasum -a 256 render_portraits.py entrypoint.sh)
} | shasum -a 256 | cut -c1-12
