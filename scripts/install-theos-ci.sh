#!/usr/bin/env bash
set -euo pipefail

: "${THEOS:?THEOS must be set}"

THEOS_SHA="3fc2483acaacdd498d52585cd335a3313834b409"
TOOLCHAIN_URL="https://github.com/L1ghtmann/llvm-project/releases/download/test-210562a/iOSToolchain-x86_64.tar.xz"
SDK_URL="https://github.com/theos/sdks/releases/download/master-146e41f/iPhoneOS12.4.sdk.tar.xz"

mkdir -p "$THEOS"
git -C "$THEOS" init
git -C "$THEOS" remote add origin https://github.com/theos/theos.git
git -C "$THEOS" fetch --depth=1 origin "$THEOS_SHA"
git -C "$THEOS" checkout FETCH_HEAD
# Do not pass --depth=1 to submodules; non-tip pinned commits fail with "unadvertised object".
git -C "$THEOS" submodule update --init --recursive

mkdir -p "$THEOS/toolchain" "$THEOS/sdks"
curl -fsSL "$TOOLCHAIN_URL" | tar -xJ -C "$THEOS/toolchain"
curl -fsSL "$SDK_URL" | tar -xJ -C "$THEOS/sdks"

test -x "$THEOS/toolchain/linux/iphone/bin/clang"
test -d "$THEOS/sdks/iPhoneOS12.4.sdk"
