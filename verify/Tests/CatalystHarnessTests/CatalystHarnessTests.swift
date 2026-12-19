import Foundation
import XCTest
import TzProbe
import Valhalla
import ValhallaConfigModels

/// Runs Valhalla on Mac Catalyst the way GuideAI does: write the config JSON
/// next to the extract, then build the engine with `Valhalla(configPath:)`.
final class CatalystHarnessTests: XCTestCase {

    private func engine() throws -> (Valhalla, URL) {
        #if !targetEnvironment(macCatalyst)
        XCTFail("not running as Mac Catalyst")
        #endif
        // The Andorra extract the fork's own tests use (or HARNESS_EXTRACT).
        let bundled = ProcessInfo.processInfo.environment["HARNESS_EXTRACT"].map { URL(fileURLWithPath: $0) }
            ?? URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("apple/Tests/ValhallaTests/TestData/valhalla_tiles.tar")
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("catalyst-harness-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let tar = dir.appendingPathComponent("routing.tar")
        try FileManager.default.copyItem(at: bundled, to: tar)

        let configURL = dir.appendingPathComponent("valhalla-config.json")
        try JSONEncoder().encode(try ValhallaConfig(tileExtractTar: tar)).write(to: configURL)

        let started = Date()
        let valhalla = try Valhalla(configPath: configURL.path)
        print("HARNESS engine built in \(String(format: "%.3f", Date().timeIntervalSince(started))) s from \(configURL.path)")
        return (valhalla, dir)
    }

    func testEngineFindsTzdataAndRoutes() throws {
        let (valhalla, dir) = try engine()
        defer { valhalla.close(); try? FileManager.default.removeItem(at: dir) }

        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        let tzdata = library.appendingPathComponent("tzdata")
        let zones = (try? FileManager.default.contentsOfDirectory(atPath: tzdata.path)) ?? []
        print("HARNESS tzdata at \(tzdata.path): \(zones.count) entries")
        XCTAssertFalse(zones.isEmpty, "tzdata was not installed into Library/tzdata")

        // A timed route makes Valhalla load the timezone database (date::tzdb),
        // which on the iOS path reads Library/tzdata through date::iOSUtils.
        let request = """
        {"locations":[{"lat":42.5063,"lon":1.5218},{"lat":42.5086,"lon":1.5394}],
         "costing":"auto","units":"kilometers",
         "date_time":{"type":1,"value":"2026-12-19T08:00"}}
        """
        let raw = try valhalla.route(rawRequest: request)
        let json = try JSONSerialization.jsonObject(with: Data(raw.utf8)) as! [String: Any]
        let trip = json["trip"] as! [String: Any]
        let legs = trip["legs"] as! [[String: Any]]
        let shape = legs[0]["shape"] as! String
        let summary = trip["summary"] as! [String: Any]
        let locations = trip["locations"] as! [[String: Any]]
        print("HARNESS status: \(trip["status_message"] ?? "?")")
        print("HARNESS polyline length: \(shape.count) characters, \(decode(shape).count) points")
        print("HARNESS length \(summary["length"] ?? "?") km, time \(summary["time"] ?? "?") s")
        print("HARNESS origin \(locations.first ?? [:])")
        print("HARNESS destination \(locations.last ?? [:])")
        XCTAssertEqual(trip["status_message"] as? String, "Found route between points")
        XCTAssertGreaterThan(decode(shape).count, 2)

        // The Andorra fixture tiles carry no time zone ids, so the route above
        // does not reach the timezone database. Load it directly, the way
        // valhalla::baldr::DateTime does (date::get_tzdb / locate_zone).
        var buffer = [CChar](repeating: 0, count: 512)
        let status = harness_tz_probe(&buffer, buffer.count)
        let summary2 = String(cString: buffer)
        print("HARNESS \(summary2)")
        XCTAssertEqual(status, 0, summary2)
    }

    func testOutsideTilesIsACleanError() throws {
        let (valhalla, dir) = try engine()
        defer { valhalla.close(); try? FileManager.default.removeItem(at: dir) }
        let request = """
        {"locations":[{"lat":31.76,"lon":-106.48},{"lat":31.79,"lon":-106.42}],"costing":"auto"}
        """
        XCTAssertThrowsError(try valhalla.route(rawRequest: request)) { error in
            print("HARNESS outside tiles -> \(error)")
        }
    }

    /// Valhalla shapes are polyline6.
    private func decode(_ encoded: String) -> [(Double, Double)] {
        var points: [(Double, Double)] = []
        var index = encoded.startIndex
        var lat = 0, lon = 0
        func next() -> Int {
            var result = 0, shift = 0, byte = 0
            repeat {
                byte = Int(encoded[index].asciiValue!) - 63
                index = encoded.index(after: index)
                result |= (byte & 0x1f) << shift
                shift += 5
            } while byte >= 0x20
            return (result & 1) != 0 ? ~(result >> 1) : result >> 1
        }
        while index < encoded.endIndex {
            lat += next(); lon += next()
            points.append((Double(lat) / 1e6, Double(lon) / 1e6))
        }
        return points
    }
}
