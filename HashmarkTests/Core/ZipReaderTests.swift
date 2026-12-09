import XCTest
import Compression
@testable import HashmarkCore

final class ZipReaderTests: XCTestCase {

    func testReadStoredEntry() throws {
        let content = Data("Hello, Zip!".utf8)
        let zip = TestZipBuilder()
        zip.addStored(path: "test.txt", data: content)
        let data = zip.build()

        let reader = try ZipReader(data: data)
        XCTAssertEqual(reader.entries.count, 1)
        XCTAssertEqual(reader.entries[0].path, "test.txt")
        let read = try reader.readEntry(reader.entries[0])
        XCTAssertEqual(read, content)
    }

    func testReadDeflatedEntry() throws {
        let content = Data(String(repeating: "ABCDEFGH", count: 100).utf8)
        let zip = TestZipBuilder()
        zip.addDeflated(path: "repeated.txt", data: content)
        let data = zip.build()

        let reader = try ZipReader(data: data)
        XCTAssertEqual(reader.entries.count, 1)
        let read = try reader.readEntry(reader.entries[0])
        XCTAssertEqual(read, content)
    }

    func testMultipleEntries() throws {
        let zip = TestZipBuilder()
        zip.addStored(path: "a.txt", data: Data("aaa".utf8))
        zip.addStored(path: "b.txt", data: Data("bbb".utf8))
        zip.addStored(path: "dir/c.txt", data: Data("ccc".utf8))
        let data = zip.build()

        let reader = try ZipReader(data: data)
        XCTAssertEqual(reader.entries.count, 3)
        XCTAssertEqual(try reader.readString(reader.entry(named: "a.txt")!), "aaa")
        XCTAssertEqual(try reader.readString(reader.entry(named: "b.txt")!), "bbb")
        XCTAssertEqual(try reader.readString(reader.entry(named: "dir/c.txt")!), "ccc")
    }

    func testEntryNamed() throws {
        let zip = TestZipBuilder()
        zip.addStored(path: "hello.xml", data: Data("<xml/>".utf8))
        let reader = try ZipReader(data: zip.build())
        XCTAssertNotNil(reader.entry(named: "hello.xml"))
        XCTAssertNil(reader.entry(named: "missing.xml"))
    }

    func testEntriesUnderDirectory() throws {
        let zip = TestZipBuilder()
        zip.addStored(path: "word/document.xml", data: Data("<doc/>".utf8))
        zip.addStored(path: "word/styles.xml", data: Data("<styles/>".utf8))
        zip.addStored(path: "[Content_Types].xml", data: Data("<ct/>".utf8))
        let reader = try ZipReader(data: zip.build())
        let wordEntries = reader.entries(under: "word")
        XCTAssertEqual(wordEntries.count, 2)
    }

    func testPathTraversalRejected() throws {
        let zip = TestZipBuilder()
        zip.addStored(path: "../etc/passwd", data: Data("evil".utf8))
        XCTAssertThrowsError(try ZipReader(data: zip.build())) { error in
            XCTAssertEqual(error as? ImportFailure, .zipLimits)
        }
    }

    func testTooManyEntriesRejected() throws {
        let zip = TestZipBuilder()
        for i in 0...ZipReader.maxEntries {
            zip.addStored(path: "file\(i).txt", data: Data("x".utf8))
        }
        XCTAssertThrowsError(try ZipReader(data: zip.build())) { error in
            XCTAssertEqual(error as? ImportFailure, .zipLimits)
        }
    }

    func testTooLargeUncompressedRejected() throws {
        let zip = TestZipBuilder()
        zip.addBomb(path: "big.bin", uncompressedSize: UInt32(ZipReader.maxUncompressedTotal + 1), compressedSize: 10)
        XCTAssertThrowsError(try ZipReader(data: zip.build())) { error in
            XCTAssertEqual(error as? ImportFailure, .tooLarge)
        }
    }

    func testCorruptDataThrows() {
        XCTAssertThrowsError(try ZipReader(data: Data("not a zip".utf8))) { error in
            XCTAssertEqual(error as? ImportFailure, .corrupt)
        }
    }

    func testEmptyZipThrows() {
        XCTAssertThrowsError(try ZipReader(data: Data())) { error in
            XCTAssertEqual(error as? ImportFailure, .corrupt)
        }
    }

    func testZipBombRejected() throws {
        let zip = TestZipBuilder()
        zip.addBomb(path: "bomb.bin", uncompressedSize: 10_000_000, compressedSize: 10)
        XCTAssertThrowsError(try {
            let reader = try ZipReader(data: zip.build())
            _ = try reader.readEntry(reader.entries[0])
        }()) { error in
            XCTAssertTrue(error is ImportFailure, "\(error)")
        }
    }
}

private class TestZipBuilder {
    private struct RawEntry {
        let path: String
        let compressedData: Data
        let uncompressedSize: UInt32
        let crc32: UInt32
        let method: UInt16
    }

    private var rawEntries: [RawEntry] = []

    func addStored(path: String, data: Data) {
        rawEntries.append(RawEntry(
            path: path,
            compressedData: data,
            uncompressedSize: UInt32(data.count),
            crc32: data.crc32(),
            method: 0
        ))
    }

    func addDeflated(path: String, data: Data) {
        let compressed = deflate(data)
        rawEntries.append(RawEntry(
            path: path,
            compressedData: compressed,
            uncompressedSize: UInt32(data.count),
            crc32: data.crc32(),
            method: 8
        ))
    }

    func addBomb(path: String, uncompressedSize: UInt32, compressedSize: Int) {
        let fakeCompressed = Data(repeating: 0, count: compressedSize)
        rawEntries.append(RawEntry(
            path: path,
            compressedData: fakeCompressed,
            uncompressedSize: uncompressedSize,
            crc32: 0,
            method: 8
        ))
    }

    func build() -> Data {
        var out = Data()
        var localOffsets: [Int] = []

        for entry in rawEntries {
            localOffsets.append(out.count)
            let nameData = Data(entry.path.utf8)
            out.append(uint32: 0x04034b50)
            out.append(uint16: 20)
            out.append(uint16: 0)
            out.append(uint16: entry.method)
            out.append(uint16: 0)
            out.append(uint16: 0)
            out.append(uint32: entry.crc32)
            out.append(uint32: UInt32(entry.compressedData.count))
            out.append(uint32: entry.uncompressedSize)
            out.append(uint16: UInt16(nameData.count))
            out.append(uint16: 0)
            out.append(nameData)
            out.append(entry.compressedData)
        }

        let cdStart = out.count
        for (i, entry) in rawEntries.enumerated() {
            let nameData = Data(entry.path.utf8)
            out.append(uint32: 0x02014b50)
            out.append(uint16: 20)
            out.append(uint16: 20)
            out.append(uint16: 0)
            out.append(uint16: entry.method)
            out.append(uint16: 0)
            out.append(uint16: 0)
            out.append(uint32: entry.crc32)
            out.append(uint32: UInt32(entry.compressedData.count))
            out.append(uint32: entry.uncompressedSize)
            out.append(uint16: UInt16(nameData.count))
            out.append(uint16: 0)
            out.append(uint16: 0)
            out.append(uint16: 0)
            out.append(uint16: 0)
            out.append(uint32: 0)
            out.append(uint32: UInt32(localOffsets[i]))
            out.append(nameData)
        }
        let cdEnd = out.count

        out.append(uint32: 0x06054b50)
        out.append(uint16: 0)
        out.append(uint16: 0)
        out.append(uint16: UInt16(rawEntries.count))
        out.append(uint16: UInt16(rawEntries.count))
        out.append(uint32: UInt32(cdEnd - cdStart))
        out.append(uint32: UInt32(cdStart))
        out.append(uint16: 0)

        return out
    }

    private func deflate(_ data: Data) -> Data {
        let bufferSize = max(data.count, 128)
        var dest = Data(count: bufferSize)
        let written = data.withUnsafeBytes { src in
            dest.withUnsafeMutableBytes { dst in
                guard let srcPtr = src.baseAddress, let dstPtr = dst.baseAddress else { return 0 }
                return compression_encode_buffer(
                    dstPtr.assumingMemoryBound(to: UInt8.self), bufferSize,
                    srcPtr.assumingMemoryBound(to: UInt8.self), data.count,
                    nil,
                    COMPRESSION_ZLIB
                )
            }
        }
        return dest.prefix(written)
    }
}

private extension Data {
    mutating func append(uint16 value: UInt16) {
        var v = value.littleEndian
        append(Data(bytes: &v, count: 2))
    }

    mutating func append(uint32 value: UInt32) {
        var v = value.littleEndian
        append(Data(bytes: &v, count: 4))
    }

    func crc32() -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in self {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                crc = (crc >> 1) ^ (crc & 1 == 1 ? 0xEDB88320 : 0)
            }
        }
        return crc ^ 0xFFFFFFFF
    }
}
