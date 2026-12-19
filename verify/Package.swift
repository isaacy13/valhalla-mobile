// swift-tools-version:5.9
import Foundation
import PackageDescription

// Mac Catalyst harness for the valhalla-mobile Catalyst slice.
//
// HARNESS_VALHALLA=local  -> the fork checkout one level up (set
//                            VALHALLA_MOBILE_DEV=true too, so it links
//                            build/apple/valhalla-wrapper.xcframework)
// otherwise               -> the published fork tag below.
let useLocal = ProcessInfo.processInfo.environment["HARNESS_VALHALLA"] == "local"
let valhalla: Package.Dependency = useLocal
    ? .package(path: "..")
    : .package(url: "https://github.com/isaacy13/valhalla-mobile", exact: "0.6.4-catalyst.1")

let package = Package(
    name: "CatalystHarness",
    platforms: [.iOS(.v17), .macCatalyst(.v17)],
    dependencies: [valhalla],
    targets: [
        // Calls the date library inside libvalhalla_all.a directly. Same
        // defines the slice was built with (MANUAL_TZ_DB: no download).
        .target(
            name: "TzProbe",
            dependencies: [.product(name: "Valhalla", package: "valhalla-mobile")],
            cxxSettings: [
                .define("USE_OS_TZDB", to: "0"),
                .define("HAS_REMOTE_API", to: "0"),
                .define("AUTO_DOWNLOAD", to: "0"),
            ]
        ),
        .testTarget(
            name: "CatalystHarnessTests",
            dependencies: ["TzProbe", .product(name: "Valhalla", package: "valhalla-mobile")]
        )
    ],
    cxxLanguageStandard: .cxx20
)
