#!/bin/sh
set -eu
arch=$1 server=$2 embed=$3 out=$4

IPXE_COMMIT=12798ec29aa8a64d8675c4378b99f5fe28447afb

case $arch in
x86_64) target=bin-x86_64-efi/snponly.efi gnu=x86_64-linux-gnu ;;
arm64) target=bin-arm64-efi/snponly.efi gnu=aarch64-linux-gnu ;;
*) echo "build-ipxe.sh: unknown arch $arch" >&2; exit 2 ;;
esac

native=$(dpkg --print-architecture)
cross=
case "$native:$arch" in
amd64:x86_64 | arm64:arm64) pkgs= ;;
*) pkgs=gcc-$(echo "$gnu" | tr _ -) cross=$gnu- ;;
esac
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -qq -y --no-install-recommends \
  ca-certificates git make gcc libc6-dev binutils perl liblzma-dev $pkgs >/dev/null

git init -q /ipxe
cd /ipxe
git fetch -q --depth 1 https://github.com/ipxe/ipxe.git "$IPXE_COMMIT"
git checkout -q FETCH_HEAD
printf '#define DOWNLOAD_PROTO_HTTPS\n#define DOWNLOAD_PROTO_TFTP\n' >src/config/local/general.h

sed "s|@DEFAULT_SERVER@|$server|" "$embed" >/tmp/embed.ipxe

roots=$(ls /usr/share/ca-certificates/mozilla/*.crt | tr '\n' ',' | sed 's/,$//')
make -s -C src -j"$(nproc)" CROSS="$cross" EMBED=/tmp/embed.ipxe \
  TRUST="$roots" CERT="$roots" "$target" >/dev/null
cp "src/$target" "$out"
echo "built $out: iPXE $IPXE_COMMIT, $arch, default server $server"
