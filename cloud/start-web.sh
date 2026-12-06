#!/bin/sh
set -eu
cd "$(dirname "$0")"

build_dir=$(mktemp -d)
trap 'rm -rf -- "$build_dir"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

mkdir "$build_dir/download" "$build_dir/context"
(
    cd "$build_dir/download"
    apt-get download busybox-static
)
set -- "$build_dir"/download/busybox-static_*.deb
dpkg-deb -x "$1" "$build_dir/package"
busybox=$(find "$build_dir/package" -type f -name busybox -print -quit)
if [ -z "$busybox" ] || ! "$busybox" --list | grep -qx httpd; then
    echo 'The installed Ubuntu package does not provide BusyBox httpd.' >&2
    exit 1
fi
install -m 0755 "$busybox" "$build_dir/context/busybox"
cp -R web "$build_dir/context/web"
cat > "$build_dir/context/Dockerfile" <<'DOCKERFILE'
FROM scratch
COPY busybox /bin/busybox
COPY web /web
USER 65534:65534
ENTRYPOINT ["/bin/busybox", "httpd", "-f", "-p", "8080", "-h", "/web"]
DOCKERFILE

docker build -t book-shelf-bridge-web:local "$build_dir/context"
docker compose up -d web
