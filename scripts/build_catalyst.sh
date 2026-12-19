#!/bin/bash
#
# Builds the Mac Catalyst (arm64) slice of valhalla-wrapper and an xcframework
# that holds it beside the published iOS device and simulator slices.
#
# The iOS slices are not rebuilt: they come from the upstream release named by
# BASE_TAG, checked against its SwiftPM checksum, so the device and simulator
# binaries stay byte for byte the ones every 0.6.4 user already links. Only the
# Catalyst slice is compiled here, from the same sources (src/valhalla at the
# submodule commit) and the same vcpkg baseline.
#
# Usage:
#   scripts/build_catalyst.sh            # build, assemble, zip, print checksum
#   JOBS=8 scripts/build_catalyst.sh     # more parallel compile jobs (default 4)
#
# Environment:
#   VCPKG_ROOT     vcpkg checkout; ./vcpkg is used (and cloned at VCPKG_TAG) if unset
#   DEVELOPER_DIR  Xcode to build with (default: xcode-select)
#   JOBS           parallel compile jobs, for vcpkg and for the wrapper (default 4)
#   MIN_FREE_GB    stop when the volume holding the repo has less free (default 25)
#
# Output:
#   build/apple/arm64-maccatalyst/libvalhalla_all.a
#   build/apple/valhalla-wrapper.xcframework
#   build/apple/valhalla-wrapper.xcframework.zip (+ its checksum on stdout)

set -euo pipefail

BASE_TAG=0.6.4
BASE_URL="https://github.com/Rallista/valhalla-mobile/releases/download/${BASE_TAG}/valhalla-wrapper.xcframework.zip"
BASE_CHECKSUM=c12b796de073e89f6b0be02cbfabf845a324166467609268d747c094d27ddb47
VCPKG_TAG=2025.10.17
# Keep in step with triplets/arm64-maccatalyst.cmake.
MACCATALYST_DEPLOYMENT_TARGET=17.0
TRIPLET=arm64-maccatalyst

JOBS=${JOBS:-4}
MIN_FREE_GB=${MIN_FREE_GB:-25}

cd "$(dirname "$0")/.."
root=$(pwd)
apple_dir=$root/build/apple
build_dir=$apple_dir/$TRIPLET
upstream_dir=$apple_dir/upstream-$BASE_TAG
xcframework=$apple_dir/valhalla-wrapper.xcframework
zip_path=$apple_dir/valhalla-wrapper.xcframework.zip

check_disk() {
    local free_gb
    free_gb=$(df -g "$root" | awk 'NR==2 {print $4}')
    if [ "$free_gb" -lt "$MIN_FREE_GB" ]; then
        echo "Error: only ${free_gb} GB free (need ${MIN_FREE_GB}); stopping." >&2
        exit 1
    fi
}

check_disk

if [ -z "${VCPKG_ROOT:-}" ]; then
    if [ ! -d "$root/vcpkg" ]; then
        git clone https://github.com/microsoft/vcpkg "$root/vcpkg"
        git -C "$root/vcpkg" checkout "$VCPKG_TAG"
    fi
    export VCPKG_ROOT=$root/vcpkg
fi
# vcpkg's pkgconfig fixup needs pkg-config (brew install pkgconf).
if ! command -v pkg-config >/dev/null; then
    echo "Error: pkg-config not found; brew install pkgconf" >&2
    exit 1
fi
if [ ! -x "$VCPKG_ROOT/vcpkg" ]; then
    "$VCPKG_ROOT/bootstrap-vcpkg.sh" -disableMetrics
fi

if [ ! -f "$root/src/valhalla/CMakeLists.txt" ]; then
    git submodule update --init --recursive
fi

export VCPKG_MAX_CONCURRENCY=$JOBS
sdk_path=$(xcrun --sdk macosx --show-sdk-path)
catalyst_flags="-target arm64-apple-ios${MACCATALYST_DEPLOYMENT_TARGET}-macabi -isystem ${sdk_path}/System/iOSSupport/usr/include -iframework ${sdk_path}/System/iOSSupport/System/Library/Frameworks"

echo "== Building the Catalyst slice ($TRIPLET, iOS ${MACCATALYST_DEPLOYMENT_TARGET} macabi, $JOBS jobs)"
echo "   Xcode: $(xcodebuild -version | head -1), SDK: $sdk_path"
mkdir -p "$build_dir"
generator="Unix Makefiles"
if command -v ninja >/dev/null; then generator=Ninja; fi

# Darwin + macosx sysroot + the -macabi triple in every flag set. CMake would
# otherwise add -mmacosx-version-min, so no deployment target is given.
cmake -S "$root/src" -B "$build_dir" -G "$generator" \
    -DCMAKE_TOOLCHAIN_FILE="$VCPKG_ROOT/scripts/buildsystems/vcpkg.cmake" \
    -DVCPKG_TARGET_TRIPLET=$TRIPLET \
    -DVCPKG_OVERLAY_TRIPLETS="$root/triplets" \
    -DVCPKG_INSTALL_OPTIONS="--x-buildtrees-root=$build_dir/vcpkg-buildtrees" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_SYSTEM_NAME=Darwin \
    -DCMAKE_OSX_SYSROOT=macosx \
    -DCMAKE_OSX_ARCHITECTURES=arm64 \
    -DCMAKE_OSX_DEPLOYMENT_TARGET= \
    -DCMAKE_C_FLAGS="$catalyst_flags" \
    -DCMAKE_CXX_FLAGS="$catalyst_flags" \
    -DCMAKE_OBJC_FLAGS="$catalyst_flags" \
    -DCMAKE_OBJCXX_FLAGS="$catalyst_flags" \
    -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
    -DVALHALLA_MOBILE_MACCATALYST=ON

check_disk
cmake --build "$build_dir" --config Release --target install --parallel "$JOBS"
check_disk

echo "== Checking that every object is a Catalyst object"
libtool -static -o "$build_dir/libvalhalla_all.a" "$build_dir"/install/lib/*.a
bad=$(otool -l "$build_dir/libvalhalla_all.a" | awk '/^.*\.a\(.*\):$/ {obj=$0} /platform / && $2 != 6 {print obj, $2}' | sort -u)
if [ -n "$bad" ]; then
    echo "Error: objects that are not MACCATALYST (platform 6):" >&2
    echo "$bad" >&2
    exit 1
fi
# grep -q would close the pipe early and, under pipefail, fail the check.
if ! nm "$build_dir/libvalhalla_all.a" 2>/dev/null | grep "T .*iOSUtils.*get_tzdata_path" >/dev/null; then
    echo "Error: date::iOSUtils::get_tzdata_path is missing; the date library did not take its iOS path." >&2
    exit 1
fi

echo "== Checking that the installed headers compile for Catalyst"
probe=$(mktemp -t valhalla_header_probe)
printf '#import <include/main.h>\n' > "$probe"
# shellcheck disable=SC2086
xcrun --sdk macosx clang++ -x objective-c++ -std=c++20 -fsyntax-only \
    -isysroot "$sdk_path" $catalyst_flags -I "$build_dir/install/include" "$probe"
rm -f "$probe"

echo "== Fetching the published $BASE_TAG iOS slices"
if [ ! -d "$upstream_dir/valhalla-wrapper.xcframework" ]; then
    rm -rf "$upstream_dir" && mkdir -p "$upstream_dir"
    curl -fsSL -o "$upstream_dir/base.zip" "$BASE_URL"
    actual=$(shasum -a 256 "$upstream_dir/base.zip" | awk '{print $1}')
    if [ "$actual" != "$BASE_CHECKSUM" ]; then
        echo "Error: $BASE_URL checksum $actual, expected $BASE_CHECKSUM" >&2
        exit 1
    fi
    (cd "$upstream_dir" && unzip -q base.zip)
fi
base=$upstream_dir/valhalla-wrapper.xcframework

echo "== Assembling the xcframework"
rm -rf "$xcframework" "$zip_path"
xcodebuild -create-xcframework \
    -library "$base/ios-arm64/libvalhalla_all.a" -headers "$base/ios-arm64/Headers" \
    -library "$base/ios-arm64_x86_64-simulator/libvalhalla_all.a" -headers "$base/ios-arm64_x86_64-simulator/Headers" \
    -library "$build_dir/libvalhalla_all.a" -headers "$build_dir/install/include" \
    -output "$xcframework"

(cd "$apple_dir" && zip -qry "$(basename "$zip_path")" "$(basename "$xcframework")")
checksum=$(swift package compute-checksum "$zip_path")

echo "== Done"
for slice in "$xcframework"/*/; do
    echo "   $(basename "$slice"): $(lipo -info "$slice/libvalhalla_all.a" | sed 's/.*are: //;s/.*architecture: //')"
done
echo "   zip: $zip_path"
echo "   checksum: $checksum"
