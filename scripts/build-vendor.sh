#!/usr/bin/env bash
# Builds the native static libraries Nexus links against:
#   - OpenSSL 3.5 LTS (static, arm64, macOS 14+)
#   - libtorrent-rasterbar 2.0.15 (static, arm64, macOS 14+)
# Output: Vendor/libtorrent/{include,lib}
#
# Requirements: cmake, ninja, boost headers (brew install cmake ninja boost)
# The build is reproducible: versions and SHA-256 checksums are pinned below.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PREFIX="$ROOT/Vendor/libtorrent"
WORK="${NEXUS_VENDOR_WORK:-$ROOT/.vendor-build}"
MACOS_MIN="14.0"
ARCH="${NEXUS_ARCH:-arm64}"

OPENSSL_VERSION="3.5.4"
OPENSSL_URL="https://github.com/openssl/openssl/releases/download/openssl-${OPENSSL_VERSION}/openssl-${OPENSSL_VERSION}.tar.gz"
LIBTORRENT_VERSION="2.0.15"
LIBTORRENT_URL="https://github.com/arvidn/libtorrent/releases/download/v${LIBTORRENT_VERSION}/libtorrent-rasterbar-${LIBTORRENT_VERSION}.tar.gz"
# Optional pinned checksums (set to verify; recorded into Vendor/VERSIONS.txt after first build)
OPENSSL_SHA256="${OPENSSL_SHA256:-967311f84955316969bdb1d8d4b983718ef42338639c621ec4c34fddef355e99}"
LIBTORRENT_SHA256="${LIBTORRENT_SHA256:-5e2e79129823b7ea48721164c32b5aaf83d3fd733b5502100f6705b29f27bb02}"

BOOST_INCLUDE="${BOOST_INCLUDE:-$(brew --prefix boost 2>/dev/null)/include}"

log() { printf '\033[1;34m[vendor]\033[0m %s\n' "$*" >&2; }
die() { printf '\033[1;31m[vendor] error:\033[0m %s\n' "$*" >&2; exit 1; }

command -v cmake >/dev/null || die "cmake not found (brew install cmake)"
command -v ninja >/dev/null || die "ninja not found (brew install ninja)"
[ -f "$BOOST_INCLUDE/boost/version.hpp" ] || die "boost headers not found at $BOOST_INCLUDE (brew install boost)"

if [ -f "$PREFIX/lib/libtorrent-rasterbar.a" ] && [ -f "$PREFIX/lib/libssl.a" ] && [ "${NEXUS_VENDOR_FORCE:-0}" != "1" ]; then
  log "vendor libraries already built at $PREFIX (set NEXUS_VENDOR_FORCE=1 to rebuild)"
  exit 0
fi

mkdir -p "$WORK" "$PREFIX"
cd "$WORK"

fetch() { # url file expected_sha
  local url="$1" file="$2" sha="$3"
  if [ ! -f "$file" ]; then
    log "downloading $url"
    curl -fL --retry 3 -o "$file.part" "$url"
    mv "$file.part" "$file"
  fi
  local actual
  actual="$(shasum -a 256 "$file" | awk '{print $1}')"
  if [ -n "$sha" ] && [ "$sha" != "$actual" ]; then
    die "checksum mismatch for $file: expected $sha got $actual"
  fi
  echo "$actual"
}

export MACOSX_DEPLOYMENT_TARGET="$MACOS_MIN"
JOBS="$(sysctl -n hw.ncpu)"

# ---------- OpenSSL ----------
OSSL_SHA="$(fetch "$OPENSSL_URL" "openssl-${OPENSSL_VERSION}.tar.gz" "$OPENSSL_SHA256")"
if [ ! -f "$PREFIX/lib/libssl.a" ]; then
  log "building OpenSSL $OPENSSL_VERSION ($ARCH, macOS $MACOS_MIN)"
  rm -rf "openssl-${OPENSSL_VERSION}"
  tar xzf "openssl-${OPENSSL_VERSION}.tar.gz"
  pushd "openssl-${OPENSSL_VERSION}" >/dev/null
  target="darwin64-arm64-cc"; [ "$ARCH" = "x86_64" ] && target="darwin64-x86_64-cc"
  ./Configure "$target" no-shared no-tests no-docs no-apps no-module no-legacy \
     --prefix="$PREFIX" --libdir=lib --openssldir=/private/etc/ssl \
     "-mmacosx-version-min=$MACOS_MIN" >/dev/null
  make -j"$JOBS" build_libs >/dev/null
  make install_dev >/dev/null
  popd >/dev/null
fi

# ---------- libtorrent ----------
LT_SHA="$(fetch "$LIBTORRENT_URL" "libtorrent-rasterbar-${LIBTORRENT_VERSION}.tar.gz" "$LIBTORRENT_SHA256")"
log "building libtorrent-rasterbar $LIBTORRENT_VERSION ($ARCH, macOS $MACOS_MIN)"
rm -rf "libtorrent-rasterbar-${LIBTORRENT_VERSION}" lt-build
tar xzf "libtorrent-rasterbar-${LIBTORRENT_VERSION}.tar.gz"
cmake -S "libtorrent-rasterbar-${LIBTORRENT_VERSION}" -B lt-build -G Ninja \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_OSX_ARCHITECTURES="$ARCH" \
  -DCMAKE_OSX_DEPLOYMENT_TARGET="$MACOS_MIN" \
  -DCMAKE_CXX_STANDARD=17 \
  -DCMAKE_INSTALL_PREFIX="$PREFIX" \
  -DBUILD_SHARED_LIBS=OFF \
  -Dencryption=ON -Ddeprecated-functions=OFF -Dlogging=OFF \
  -Dpython-bindings=OFF -Dbuild_tests=OFF -Dbuild_examples=OFF -Dbuild_tools=OFF \
  -DOPENSSL_ROOT_DIR="$PREFIX" -DOPENSSL_USE_STATIC_LIBS=ON \
  -DBoost_INCLUDE_DIR="$BOOST_INCLUDE" -DBOOST_ROOT="$(dirname "$BOOST_INCLUDE")" \
  >/dev/null
cmake --build lt-build -j"$JOBS"
cmake --install lt-build >/dev/null

# Copy the boost headers libtorrent's public headers need (header-only usage).
if [ ! -d "$PREFIX/include/boost" ]; then
  log "copying boost headers"
  cp -R "$BOOST_INCLUDE/boost" "$PREFIX/include/boost"
fi

cat > "$ROOT/Vendor/VERSIONS.txt" <<EOF
openssl ${OPENSSL_VERSION} sha256=${OSSL_SHA} license=Apache-2.0
libtorrent-rasterbar ${LIBTORRENT_VERSION} sha256=${LT_SHA} license=BSD-3-Clause
boost (headers) $(grep 'define BOOST_LIB_VERSION' "$BOOST_INCLUDE/boost/version.hpp" | awk '{print $3}' | tr -d '"') license=BSL-1.0
deployment-target macOS ${MACOS_MIN} arch ${ARCH}
EOF
log "done -> $PREFIX"
ls -la "$PREFIX/lib"
