#!/usr/bin/env bash
# Builds the built-in assistant's server, llama-server from llama.cpp, into vendor/ (ADR-0021).
# From source at a pinned commit: one static arm64 binary, without the web UI, downloads or TLS it has no use for.
set -euo pipefail

COMMIT=1579b02545274244eb159d204218d8dfab37baf0 # v1.1.1

cd "$(dirname "$0")/.."
OUT=vendor/llama-server
[ "$(cat vendor/llama-server.commit 2>/dev/null)" = "$COMMIT" ] && [ -x "$OUT" ] && exit 0
command -v cmake >/dev/null || { echo "Install CMake first: brew install cmake" >&2; exit 1; }

SOURCE=vendor/llama.cpp
rm -rf "$SOURCE" && mkdir -p "$SOURCE"
git -C "$SOURCE" init -q
git -C "$SOURCE" -c credential.helper= fetch -q --depth 1 https://github.com/ggml-org/llama.cpp.git "$COMMIT"
git -C "$SOURCE" checkout -q FETCH_HEAD

cmake -S "$SOURCE" -B "$SOURCE/build" -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DCMAKE_OSX_DEPLOYMENT_TARGET=15.0 -DBUILD_SHARED_LIBS=OFF -DGGML_NATIVE=OFF -DGGML_METAL_EMBED_LIBRARY=ON \
  -DLLAMA_BUILD_TESTS=OFF -DLLAMA_BUILD_EXAMPLES=OFF -DLLAMA_BUILD_APP=OFF -DLLAMA_BUILD_UI=OFF \
  -DLLAMA_USE_PREBUILT_UI=OFF -DLLAMA_OPENSSL=OFF -DLLAMA_SUBPROCESS=OFF -Wno-dev >/dev/null
cmake --build "$SOURCE/build" --target llama-server -j "$(sysctl -n hw.ncpu)" >/dev/null
cp "$SOURCE/build/bin/llama-server" "$OUT"
strip -x "$OUT"
# Its own licence and those of the code it bundles.
(cd "$SOURCE" && cat LICENSE $(git ls-files 'licenses/*' 'vendor/**/LICENSE*')) > vendor/llama.cpp-LICENSE
echo "$COMMIT" > vendor/llama-server.commit
rm -rf "$SOURCE"
