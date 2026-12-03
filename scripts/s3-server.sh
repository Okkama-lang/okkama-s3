#!/usr/bin/env bash
# Starts or stops an S3-compatible server in Docker for the live tests.
#
#     scripts/s3-server.sh start minio       # MinIO RELEASE.2025-09-07T16-13-09Z on 127.0.0.1:19400
#     scripts/s3-server.sh start versitygw   # Versity S3 Gateway v1.11.0 on 127.0.0.1:19410
#     scripts/s3-server.sh stop minio
#     scripts/s3-server.sh env minio         # the variables tests/live.ok reads, for eval
#
# Both servers run with the throwaway test credentials below and keep their
# data inside the container, which is removed when it stops.
#
# MinIO publishes no container images or downloads any more (the open-source
# project is archived), so the official linux binary of its last release is
# taken from github.com/minio/minio's release assets, checked against the
# sha256 pinned here, and run in a pinned debian:12-slim container.
set -euo pipefail

action="${1:?start, stop or env}"
server="${2:?minio or versitygw}"

# Test-only credentials, not secrets: the servers live for one test run on
# 127.0.0.1.
ACCESS_KEY="okkama-test"
SECRET_KEY="okkama-test-secret"

MINIO_RELEASE="RELEASE.2025-09-07T16-13-09Z"
MINIO_SHA256_AMD64="7c5bd8512c6e966455b1d198209358b2d191c77a83ab377c4073281065fb855f"
MINIO_SHA256_ARM64="5c83cd2cf151717ba0243f73e1c7802ff36e272b67144bdd7f1f7d684fd6f03d"
DEBIAN_IMAGE="debian:12-slim@sha256:e67eeead736ff7bbe258ef088bff683635c561b1fcfefad0806c1df4ab49ce0e"
VERSITYGW_IMAGE="versity/versitygw:v1.11.0@sha256:8319a530d08d537426e2f855bae5280709795dc73a3f0c347973ef915d6343c5"

here="$(cd "$(dirname "$0")/.." && pwd)"
cache="$here/.test/servers"

case "$server" in
    minio) port=19400 ;;
    versitygw) port=19410 ;;
    *) echo "unknown server: $server" >&2; exit 2 ;;
esac
name="okkama-s3-$server"

minio_binary() {
    local arch sum
    case "$(docker info --format '{{.Architecture}}')" in
        x86_64|amd64) arch=amd64; sum="$MINIO_SHA256_AMD64" ;;
        aarch64|arm64) arch=arm64; sum="$MINIO_SHA256_ARM64" ;;
        *) echo "no MinIO binary for this Docker architecture" >&2; exit 1 ;;
    esac
    local file="$cache/minio.linux-$arch.$MINIO_RELEASE"
    mkdir -p "$cache"
    if [[ ! -f "$file" ]]; then
        curl -fsSL -o "$file.part" \
            "https://github.com/minio/minio/releases/download/$MINIO_RELEASE/minio.linux-$arch.$MINIO_RELEASE"
        mv "$file.part" "$file"
    fi
    local actual
    if command -v sha256sum >/dev/null; then
        actual="$(sha256sum "$file" | awk '{print $1}')"
    else
        actual="$(shasum -a 256 "$file" | awk '{print $1}')"
    fi
    if [[ "$actual" != "$sum" ]]; then
        echo "MinIO binary checksum mismatch: expected $sum, got $actual" >&2
        rm -f "$file"
        exit 1
    fi
    chmod +x "$file"
    echo "$file"
}

wait_ready() {
    for _ in $(seq 1 60); do
        if curl -s -o /dev/null "http://127.0.0.1:$port/"; then
            return 0
        fi
        sleep 1
    done
    docker logs "$name" >&2 || true
    echo "$server did not come up on port $port" >&2
    exit 1
}

case "$action" in
    start)
        docker rm -f "$name" >/dev/null 2>&1 || true
        if [[ "$server" == minio ]]; then
            binary="$(minio_binary)"
            docker run -d --rm --name "$name" -p "127.0.0.1:$port:9000" --memory 1g \
                -e MINIO_ROOT_USER="$ACCESS_KEY" -e MINIO_ROOT_PASSWORD="$SECRET_KEY" \
                -v "$binary:/usr/local/bin/minio:ro" \
                "$DEBIAN_IMAGE" minio server /data >/dev/null
        else
            docker run -d --rm --name "$name" -p "127.0.0.1:$port:7070" --memory 1g \
                --entrypoint sh "$VERSITYGW_IMAGE" \
                -c "mkdir -p /data && exec versitygw --access $ACCESS_KEY --secret $SECRET_KEY posix /data" >/dev/null
        fi
        wait_ready
        echo "$server is up on http://127.0.0.1:$port" >&2
        ;;
    stop)
        docker rm -f "$name" >/dev/null 2>&1 || true
        ;;
    env)
        echo "export S3_ENDPOINT=http://127.0.0.1:$port S3_BUCKET=okkama-live AWS_REGION=us-east-1"
        echo "export AWS_ACCESS_KEY_ID=$ACCESS_KEY AWS_SECRET_ACCESS_KEY=$SECRET_KEY"
        ;;
    *)
        echo "unknown action: $action" >&2
        exit 2
        ;;
esac
