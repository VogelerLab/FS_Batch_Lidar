#!/usr/bin/env bash
# author: Daniel Rode


# Exit on error
set -e

# Change directory to where this script is
cd "$(dirname "$0")"

# Log output
exec > >(tee "$(basename "$0").log") 2>&1

# Build and tag container image
podman build --tag fslidar:latest .
query='{{index .Config.Labels "VERSION"}}'  # Pulls ver # from image label
VERSION="$(podman inspect --format="$query" fslidar:latest)"
podman tag fslidar "fslidar:v$VERSION"

# Build Apptainer/Singularity image
function cleanup { rm -fr -- _tmp; }
trap cleanup EXIT
mkdir _tmp
podman save "fslidar:v$VERSION" -o _tmp/tmp-con-img.tar
export APPTAINER_TMP=_tmp/apptainer_tmp
export APPTAINER_CACHEDIR=_tmp/apptainer_cache
apptainer build "fslidar-v$VERSION.sif" docker-archive:_tmp/tmp-con-img.tar
