# Mac Catalyst (arm64), built against the macOS SDK with the iOS ABI.
#
# CMake has no Catalyst system name, so this builds as Darwin and turns every
# compile into a Catalyst one with -target arm64-apple-ios<ver>-macabi. That
# triple makes TargetConditionals.h report TARGET_OS_IPHONE and
# TARGET_OS_MACCATALYST, so code that branches on them (the date library's
# tzdata lookup) takes its iOS path. Keep the version in step with
# MACCATALYST_DEPLOYMENT_TARGET in scripts/build_catalyst.sh.
set(VCPKG_TARGET_ARCHITECTURE arm64)
set(VCPKG_CRT_LINKAGE dynamic)
set(VCPKG_LIBRARY_LINKAGE static)
# Only release libraries go into the xcframework.
set(VCPKG_BUILD_TYPE release)
set(VCPKG_CMAKE_SYSTEM_NAME Darwin)
set(VCPKG_OSX_SYSROOT macosx)
set(VCPKG_OSX_ARCHITECTURES arm64)

# The Catalyst triple sets the minimum version; a -mmacosx-version-min from a
# deployment target would only be overridden, so leave it unset.
set(_maccatalyst_min "17.0")

execute_process(
    COMMAND xcrun --sdk macosx --show-sdk-path
    OUTPUT_VARIABLE _maccatalyst_sdk
    OUTPUT_STRIP_TRAILING_WHITESPACE
    COMMAND_ERROR_IS_FATAL ANY)

# The driver does not add the iOSSupport search paths for -macabi; Xcode passes
# them explicitly, so do the same.
set(_maccatalyst_flags
    "-target arm64-apple-ios${_maccatalyst_min}-macabi -isystem ${_maccatalyst_sdk}/System/iOSSupport/usr/include -iframework ${_maccatalyst_sdk}/System/iOSSupport/System/Library/Frameworks")

set(VCPKG_C_FLAGS "${_maccatalyst_flags}")
set(VCPKG_CXX_FLAGS "-std=c++20 -stdlib=libc++ ${_maccatalyst_flags}")
set(VCPKG_LINKER_FLAGS "-target arm64-apple-ios${_maccatalyst_min}-macabi -F${_maccatalyst_sdk}/System/iOSSupport/System/Library/Frameworks")
