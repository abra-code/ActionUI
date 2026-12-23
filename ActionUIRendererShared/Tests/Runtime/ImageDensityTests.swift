// Tests/Runtime/ImageDensityTests.swift
/*
 Tests for ImageDensity: the size a PNG's declared density gives, and that only a whole pHYs chunk before
 the image data counts. The PNGs are byte arrays; no file and no display needed.
*/

import XCTest
@testable import ActionUI

final class ImageDensityTests: XCTestCase {
    private let signature: [UInt8] = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]

    private func bigEndian(_ value: UInt32) -> [UInt8] {
        (0..<4).map { UInt8(truncatingIfNeeded: value >> (24 - 8 * UInt32($0))) }
    }

    /// A chunk with a checksum of zeros, which is not read.
    private func chunk(_ name: String, _ data: [UInt8]) -> [UInt8] {
        bigEndian(UInt32(data.count)) + Array(name.utf8) + data + [0, 0, 0, 0]
    }

    private func density(_ x: UInt32, _ y: UInt32, unit: UInt8 = 1) -> [UInt8] {
        chunk("pHYs", bigEndian(x) + bigEndian(y) + [unit])
    }

    private func pointsPerPixel(_ bytes: [UInt8]) -> [Double]? {
        var position = 0
        let scale = ImageDensity.pointsPerPixel(read: { count in
            guard position + count <= bytes.count else { return nil }
            defer { position += count }
            return Array(bytes[position..<position + count])
        }, skip: { count in
            position += count // as fseek, which passes the end of a file
            return true
        })
        return scale.map { [$0.x, $0.y] }
    }

    func testADensityGivesPointsPerPixel() {
        let header = signature + chunk("IHDR", [UInt8](repeating: 0, count: 13))
        XCTAssertEqual(pointsPerPixel(header + density(5669, 5669)), [0.5, 0.5], "144 per inch")
        XCTAssertEqual(pointsPerPixel(header + density(3780, 3780)), [0.75, 0.75], "96 per inch")
        XCTAssertEqual(pointsPerPixel(header + density(5669, 2835)), [0.5, 1])
        XCTAssertEqual(pointsPerPixel(header + chunk("gAMA", [0, 0, 1, 1]) + density(5669, 5669)), [0.5, 0.5])
    }

    func testOnePointPerPixelWithoutAUsableDensity() {
        let header = signature + chunk("IHDR", [UInt8](repeating: 0, count: 13))
        XCTAssertNil(pointsPerPixel(header + density(2835, 2835)), "72 per inch")
        XCTAssertNil(pointsPerPixel(header + density(5669, 5669, unit: 0)), "a pixel's shape only")
        XCTAssertNil(pointsPerPixel(header + density(1, 1)))
        XCTAssertNil(pointsPerPixel(header + density(.max, .max)))
        XCTAssertNil(pointsPerPixel(header + chunk("IDAT", [1, 2, 3]) + density(5669, 5669)), "after the image data")
        XCTAssertNil(pointsPerPixel(header + [0xff, 0xff, 0xff, 0xff] + Array("tEXt".utf8)), "a chunk past the end")
        XCTAssertNil(pointsPerPixel(Array("GIF89a, not a PNG".utf8)))
        let whole = header + density(5669, 5669)
        for count in 0..<(whole.count - 4) {
            XCTAssertNil(pointsPerPixel(Array(whole[..<count])), "\(count) bytes")
        }
    }
}
