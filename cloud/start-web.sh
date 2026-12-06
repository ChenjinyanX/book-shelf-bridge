#!/bin/sh
set -eu
cd "$(dirname "$0")"
cache="${XDG_CACHE_HOME:-$HOME/.cache}/book-shelf-bridge"
mkdir -p "$cache"
chmod 700 "$cache"
workspace=$(mktemp -d)
trap 'rm -rf -- "$workspace"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

case "$(uname -m)" in
    x86_64) ubuntu_arch=amd64; zlib_arch=x86_64 ;;
    aarch64) ubuntu_arch=arm64; zlib_arch=arm64 ;;
    *) echo 'Unsupported CPU architecture' >&2; exit 1 ;;
esac

ubuntu_url=https://cdimage.ubuntu.com/ubuntu-base/releases/24.04/release
ubuntu_file="ubuntu-base-24.04.5-base-$ubuntu_arch.tar.gz"
zlib_url=https://github.com/heartleo/zlib/releases/download/v0.0.16
zlib_file="zlib_0.0.16_linux_$zlib_arch.tar.gz"

fetch() {
    if [ ! -f "$2" ]; then
        curl -fLsS --retry 2 --connect-timeout 15 --max-time 900 -C - "$1" -o "$2.part"
        mv "$2.part" "$2"
    fi
}

verify() (
    cd "$cache"
    checksum=$(awk -v name="$2" '$2 == name || $2 == "*" name {print $1}' "$1")
    test -n "$checksum"
    if ! printf '%s  %s\n' "$checksum" "$2" | sha256sum -c -; then
        rm -f -- "$2"
        exit 1
    fi
)

if ! docker image inspect book-shelf-bridge-ubuntu:24.04 >/dev/null 2>&1; then
    fetch "$ubuntu_url/$ubuntu_file" "$cache/$ubuntu_file"
    fetch "$ubuntu_url/SHA256SUMS" "$cache/ubuntu.sha256"
    verify ubuntu.sha256 "$ubuntu_file"
    docker import "$cache/$ubuntu_file" book-shelf-bridge-ubuntu:24.04
fi

fetch "$zlib_url/$zlib_file" "$cache/$zlib_file"
fetch "$zlib_url/checksums.txt" "$cache/zlib.sha256"
verify zlib.sha256 "$zlib_file"

mkdir "$workspace/context"
cp -R Dockerfile app web "$workspace/context/"
tar -xzf "$cache/$zlib_file" -C "$workspace/context" zlib
docker build -t book-shelf-bridge-runtime:local "$workspace/context"
docker compose up -d web
