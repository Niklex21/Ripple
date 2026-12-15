import Foundation
import XCTest
@testable import RippleCore

final class DecoderTests: XCTestCase {
    func sample(
        _ id: Int32, _ state: Int32 = 4, x: Float = 0.75, y: Float = 0.125, area: Float = 0.52, major: Float = 10
    ) -> Data {
        var data = Data(count: 96)
        data.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) in
            bytes.storeBytes(of: id, toByteOffset: 16, as: Int32.self)
            bytes.storeBytes(of: state, toByteOffset: 20, as: Int32.self)
            bytes.storeBytes(of: x, toByteOffset: 32, as: Float.self)
            bytes.storeBytes(of: y, toByteOffset: 36, as: Float.self)
            bytes.storeBytes(of: area, toByteOffset: 48, as: Float.self)
            bytes.storeBytes(of: major, toByteOffset: 60, as: Float.self)
        }
        return data
    }
    func decode(_ data: Data, _ count: Int) -> [Contact]? {
        data.withUnsafeBytes { ContactDecoder.decode($0, count: count) }
    }
    func testABI() {
        let data = sample(16, 3) + sample(33, 4, x: 0.125, y: 0.375) + sample(7, 5) + sample(13, 2)
        let result = decode(data, 4)
        XCTAssertEqual(result?.map(\.id), [16, 33])
        XCTAssertEqual(result?.map(\.point), [Point(0.75, 0.875), Point(0.125, 0.625)])
        XCTAssertEqual(decode(sample(83, 5), 1), [])
        XCTAssertEqual(decode(Data(), 0), [])
        XCTAssertTrue(decode(sample(1, major: 27), 1)?.first?.palm == true)
        XCTAssertEqual(decode(sample(1, x: -0.04, y: 1.04), 1)?.first?.point, Point(0, 0))
    }
    func testInvalidFramesAreRejected() {
        XCTAssertNil(decode(sample(0), 2))
        XCTAssertNil(decode(sample(0), -1))
        XCTAssertNil(decode(sample(0), Int.max))
        XCTAssertNil(decode(sample(0, 9), 1))
        XCTAssertNil(decode(sample(2) + sample(2), 2))
        XCTAssertNil(decode(sample(1, y: Float.nan), 1))
        XCTAssertNil(decode(sample(1, x: 10), 1))
        XCTAssertNil(decode(sample(1, area: Float.infinity), 1))
    }
}
