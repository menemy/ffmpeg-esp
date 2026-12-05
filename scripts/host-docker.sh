#!/bin/sh
# SPDX-License-Identifier: LGPL-2.1-or-later
set -eu
root=$(CDPATH='' cd -- "$(dirname "$0")/.." && pwd -P)
mkdir -p "${1:?supply an external output directory}"
out=$(CDPATH= cd -P -- "$1" && pwd -P)
case "$out/" in "$root/"*) echo "Choose an external output directory" >&2; exit 2;; esac
ca=${SSL_CERT_FILE:-/etc/ssl/certs/ca-certificates.crt}
if [ ! -s "$ca" ]; then ca=/etc/ssl/cert.pem; fi
[ -f "$ca" ] && [ -r "$ca" ] || { echo "Set SSL_CERT_FILE to a trusted PEM CA bundle" >&2; exit 2; }
ca=$(CDPATH= cd -P -- "$(dirname "$ca")" && pwd -P)/$(basename "$ca")
docker run --rm -v "$ca:/usr/local/share/bench-bootstrap-ca.pem:ro" -v "$root:/recipe:ro" -v "$out:/work" ubuntu:24.04@sha256:562111b88caa79c71391c0c4d3c2114a7d5c35915c20561fd893cb1e07929e6b sh -ec '
    export DEBIAN_FRONTEND=noninteractive
    sed -i "s|^URIs: .*|URIs: https://snapshot.ubuntu.com/ubuntu/20261125T000000Z/|" /etc/apt/sources.list.d/ubuntu.sources
    export APT_CONFIG=/tmp/bench-apt.conf
    cat > "$APT_CONFIG" <<APT
Acquire::https::CaInfo "/usr/local/share/bench-bootstrap-ca.pem";
Acquire::Check-Valid-Until "false";
APT::Update::Error-Mode "any";
APT
    apt-get -qq update
    cd /var/lib/apt/lists
    sha256sum -c /recipe/scripts/noble-inrelease.sha256
    apt-get -qq install -y --no-install-recommends build-essential pkg-config ffmpeg python3 patch xz-utils curl ca-certificates
    /recipe/tests/host.sh /work
'
