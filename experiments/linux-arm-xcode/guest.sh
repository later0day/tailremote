#!/bin/bash
# Fixed command, run only inside the pinned iDroid Darwin guest on the experiment runner.
set -euo pipefail
umask 077
[[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]]
cd /work/workspace
evidence="$PWD/.experiment-evidence"
scratch=/work/tailremote-experiment
mkdir -p "$evidence/logs" "$scratch/home" "$scratch/tmp"
export HOME="$scratch/home" TMPDIR="$scratch/tmp/"
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
unset SDKROOT CMAKE_TOOLCHAIN_FILE CMAKE_GENERATOR_PLATFORM CMAKE_GENERATOR_TOOLSET CMAKE_GENERATOR_INSTANCE
SDKROOT="$(xcrun --sdk macosx --show-sdk-path)"
export SDKROOT
export MACOSX_DEPLOYMENT_TARGET=13.0
export PATH="$PWD/.experiment-tools/cmake/CMake.app/Contents/bin:$PWD/.experiment-tools/ninja/bin:$PATH"
export ARCH=arm64
CC="$(xcrun --sdk "$SDKROOT" --find clang)"
CXX="$(xcrun --sdk "$SDKROOT" --find clang++)"
export CC CXX
export CMAKE_GENERATOR=Ninja
export TAILRTC_MBEDTLS_PREFIX="$PWD/tailrtc/.deps/mbedtls-min"

source experiments/linux-arm-xcode/stage.sh

identity() {
  uname -a
  sw_vers
  xcodebuild -version
  [[ "$(xcodebuild -version)" == $'Xcode 27.3\n'* ]]
  printf 'DEVELOPER_DIR=%s\nSDKROOT=%s\n' "$DEVELOPER_DIR" "$SDKROOT"
  [[ -d "$SDKROOT" && "$(xcrun --sdk "$SDKROOT" --show-sdk-version)" == 27.3 ]]
  xcrun --find swift
  xcrun --find clang
  swift --version
  clang --version
  [[ "$(cmake --version)" == $'cmake version 3.31.12\n'* ]]
  [[ "$(ctest --version)" == $'ctest version 3.31.12\n'* ]]
  [[ "$(ninja --version)" == 1.13.2 ]]
  cmake --version
  ctest --version
  ninja --version
  file "$(command -v cmake)" "$(command -v ctest)" "$(command -v ninja)"
  local tool arches
  for tool in cmake ctest ninja; do
    arches="$(xcrun lipo -archs "$(command -v "$tool")")"
    printf '%s arches=%s\n' "$tool" "$arches"
    [[ " $arches " == *' arm64 '* ]]
  done
  # Execute Darwin tools here, never the host Linux CMake/CTest.
  [[ "$(command -v cmake)" == /work/workspace/.experiment-tools/cmake/CMake.app/Contents/bin/cmake ]]
  [[ "$(command -v ctest)" == /work/workspace/.experiment-tools/cmake/CMake.app/Contents/bin/ctest ]]
}

product_summary() {
  local products binary
  products="$(swift build --disable-sandbox --package-path macos --scratch-path "$scratch/tailremote" -c release --arch arm64 --show-bin-path)"
  binary="$products/TailRemote"
  [[ -f "$binary" ]]
  file "$binary"
  [[ "$(xcrun lipo -archs "$binary")" == arm64 ]]
  xcrun lipo -archs "$binary"
  xcrun otool -L "$binary"
  shasum -a 256 "$binary" "$TAILRTC_MBEDTLS_PREFIX"/lib/*.a
  local library
  for library in "$TAILRTC_MBEDTLS_PREFIX"/lib/*.a; do
    [[ "$(xcrun lipo -archs "$library")" == arm64 ]]
    xcrun lipo -archs "$library"
  done
  # No app, CLI, daemon, codesign, security, TCC or installer invocation.
}

run identity identity
run minimal-xctest swift test --disable-sandbox \
  --package-path experiments/linux-arm-xcode/XCTestProbe \
  --scratch-path "$scratch/probe" -j 2 -v
# This is the unchanged production bootstrap, with a verified archive staged by the host.
# Its real uname is Darwin; its Apple ALT and thin-LTO branch must execute.
run mbedtls env VERBOSE=1 /bin/bash -x tailrtc/scripts/build_mbedtls_min.sh
run native-configure cmake -S tailrtc -B "$scratch/native" -G Ninja \
  -DCMAKE_BUILD_TYPE=Debug -DTAILRTC_CRYPTO_BACKEND=mbedtls \
  -DTAILRTC_BUILD_TESTS=ON -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DCMAKE_OSX_DEPLOYMENT_TARGET=13.0 -DCMAKE_OSX_SYSROOT="$SDKROOT" \
  -DCMAKE_EXPORT_COMPILE_COMMANDS=ON
cp "$scratch/native/compile_commands.json" "$evidence/native-compile-commands.json"
run native-build cmake --build "$scratch/native" --parallel 2 --verbose
run native-list ctest --test-dir "$scratch/native" --show-only=json-v1
cp "$evidence/logs/native-list.log" "$evidence/native-list-with-command.log"
run native-ctest ctest --test-dir "$scratch/native" --output-on-failure \
  --no-tests=error --timeout 120 --output-junit "$evidence/native-junit.xml"
export TAILRTC_DTLS_SERVER_ONLY=1
# SwiftPM Release product build, not the signed/bundled macos/build.sh release pipeline.
run tailremote-build swift build --disable-sandbox --package-path macos \
  --scratch-path "$scratch/tailremote" -c release --arch arm64 --product TailRemote -j 2 -v \
  -Xswiftc -DTAILREMOTE_RELEASE_APP -Xswiftc -Osize \
  -Xlinker -platform_version -Xlinker macos -Xlinker 13.0 -Xlinker 27.3
run product-summary product_summary
printf 'All requested experiment stages completed; full HostHTTPServerTests/320/14/8 were not run.\n' > "$evidence/completed.txt"
