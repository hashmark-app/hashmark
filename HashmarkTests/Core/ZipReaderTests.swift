import XCTest
import Compression
@testable import HashmarkCore

final class ZipReaderTests: XCTestCase {

    func testReadStoredEntry() throws {
        let content = Data("Hello, Zip!".utf8)
        let zip = ZipBuilder()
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
        let zip = ZipBuilder()
        zip.addDeflated(path: "repeated.txt", data: content)
        let data = zip.build()

        let reader = try ZipReader(data: data)
        XCTAssertEqual(reader.entries.count, 1)
        let read = try reader.readEntry(reader.entries[0])
        XCTAssertEqual(read, content)
    }

    func testMultipleEntries() throws {
        let zip = ZipBuilder()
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
        let zip = ZipBuilder()
        zip.addStored(path: "hello.xml", data: Data("<xml/>".utf8))
        let reader = try ZipReader(data: zip.build())
        XCTAssertNotNil(reader.entry(named: "hello.xml"))
        XCTAssertNil(reader.entry(named: "missing.xml"))
    }

    func testEntriesUnderDirectory() throws {
        let zip = ZipBuilder()
        zip.addStored(path: "word/document.xml", data: Data("<doc/>".utf8))
        zip.addStored(path: "word/styles.xml", data: Data("<styles/>".utf8))
        zip.addStored(path: "[Content_Types].xml", data: Data("<ct/>".utf8))
        let reader = try ZipReader(data: zip.build())
        let wordEntries = reader.entries(under: "word")
        XCTAssertEqual(wordEntries.count, 2)
    }

    func testPathTraversalRejected() throws {
        let zip = ZipBuilder()
        zip.addStored(path: "../etc/passwd", data: Data("evil".utf8))
        XCTAssertThrowsError(try ZipReader(data: zip.build())) { error in
            XCTAssertEqual(error as? ImportFailure, .zipLimits)
        }
    }

    func testTooManyEntriesRejected() throws {
        let zip = ZipBuilder()
        for i in 0...ZipReader.maxEntries {
            zip.addStored(path: "file\(i).txt", data: Data("x".utf8))
        }
        XCTAssertThrowsError(try ZipReader(data: zip.build())) { error in
            XCTAssertEqual(error as? ImportFailure, .zipLimits)
        }
    }

    func testTooLargeUncompressedRejected() throws {
        let zip = ZipBuilder()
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

    /// A slice keeps the original buffer's indices. Indexing it as if it started at 0 used to trap.
    func testSlicedInputDoesNotCrash() throws {
        let zip = ZipBuilder()
        zip.addStored(path: "sliced.txt", data: Data("slice".utf8))
        let built = zip.build()
        var padded = Data(repeating: 0xAB, count: 16)
        padded.append(built)
        let slice = padded.dropFirst(16)
        XCTAssertGreaterThan(slice.startIndex, 0)
        let reader = try ZipReader(data: slice)
        XCTAssertEqual(try reader.readString(reader.entries[0]), "slice")
    }

    /// Truncating a valid archive at every length must throw, never trap.
    func testEveryTruncationOfAValidZipThrows() throws {
        let zip = ZipBuilder()
        zip.addStored(path: "a.txt", data: Data("hello".utf8))
        zip.addDeflated(path: "dir/b.txt", data: Data(String(repeating: "xyz", count: 40).utf8))
        let built = zip.build()
        for length in 0..<built.count {
            XCTAssertThrowsError(try ZipReader(data: built.prefix(length))) { error in
                XCTAssertTrue(error is ImportFailure, "length \(length): \(error)")
            }
        }
    }

    func testZipBombRejected() throws {
        let zip = ZipBuilder()
        zip.addBomb(path: "bomb.bin", uncompressedSize: 10_000_000, compressedSize: 10)
        XCTAssertThrowsError(try {
            let reader = try ZipReader(data: zip.build())
            _ = try reader.readEntry(reader.entries[0])
        }()) { error in
            XCTAssertTrue(error is ImportFailure, "\(error)")
        }
    }
}
