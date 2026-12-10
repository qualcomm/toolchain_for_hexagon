#!/bin/sh

#  Copyright (c) 2024, Qualcomm Innovation Center, Inc. All rights reserved.
#  SPDX-License-Identifier: BSD-3-Clause

set -e

if test -z "$ARTIFACT_TAG"
then
    echo "Please set ARTIFACT_TAG env var"
    exit 1
fi

DOCKER_BUILD_ARGS="
--build-arg ARTIFACT_BASE=/usr/local/hexagon-artifacts
--build-arg ARTIFACT_TAG=${ARTIFACT_TAG}"

if test -n "$TEST_TOOLCHAIN"
then
    DOCKER_BUILD_ARGS="${DOCKER_BUILD_ARGS}
--build-arg TEST_TOOLCHAIN=${TEST_TOOLCHAIN}"
fi

#build
TOOLCHAIN_IMAGE=localhost/hexagon:latest
docker build ${DOCKER_BUILD_ARGS} -t ${TOOLCHAIN_IMAGE} -f ./Dockerfile .
docker build ${DOCKER_BUILD_ARGS} \
    --build-arg TOOLCHAIN_IMAGE=${TOOLCHAIN_IMAGE} -t hexagon-win:latest -f ./cross-win/Dockerfile .
docker build ${DOCKER_BUILD_ARGS} \
    --build-arg TOOLCHAIN_IMAGE=${TOOLCHAIN_IMAGE} -t hexagon-linux-arm64:latest -f ./cross-linux-arm64/Dockerfile .
docker build ${DOCKER_BUILD_ARGS} \
    --build-arg TOOLCHAIN_IMAGE=${TOOLCHAIN_IMAGE} -t hexagon-win-arm64:latest -f ./cross-win-arm64/Dockerfile .

#debug
docker images

#extract artifacts
for image in ${TOOLCHAIN_IMAGE} hexagon-win:latest \
             hexagon-linux-arm64:latest hexagon-win-arm64:latest; do
    docker rm -f tmp_container || /bin/true
    docker create --name tmp_container $image
    mkdir -p ./hexagon-artifacts
    docker cp tmp_container:/usr/local/hexagon-artifacts/. ./hexagon-artifacts
    docker rm tmp_container
done

# Build & validate Debian packages
docker build -t hexagon-debs:latest -f ./debian-pkg/Dockerfile .

# Extract .deb files
docker rm -f tmp_debs || /bin/true
docker create --name tmp_debs hexagon-debs:latest
docker cp tmp_debs:/root/hexagon-toolchain/debian-pkg/debs/. ./hexagon-artifacts/${ARTIFACT_TAG}/
docker rm tmp_debs

# Create tarball of .deb packages
cd ./hexagon-artifacts/${ARTIFACT_TAG}
tar czf hexagon-debs-${ARTIFACT_TAG}.tar.gz *.deb
cd -
