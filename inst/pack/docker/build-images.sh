#!/bin/bash
# Run on the build machine (internet needed once). Produces images.tar, which
# install.sh loads on the customer server with no internet.
set -euo pipefail
cd "$(dirname "$0")/.."
docker build -f docker/Dockerfile -t brass/{{app}}:{{version}} .
docker pull postgres:{{pg_version}}
docker pull nginx:{{nginx_version}}
docker save -o images.tar brass/{{app}}:{{version}} postgres:{{pg_version}} nginx:{{nginx_version}}
echo "images.tar ready ($(du -h images.tar | cut -f1)). Copy the whole pack folder to the server."
