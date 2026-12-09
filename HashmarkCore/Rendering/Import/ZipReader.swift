import Foundation
import Compression

public final class ZipReader: @unchecked Sendable {
    public static let maxUncompressedTotal = 50 * 1024 * 1024
    public static let maxCompressionRatio = 100.0
    public static let maxEntries = 1_000

    public struct Entry: Sendable {
        public let path: String
        public let uncompressedSize: UInt32
        public let compressedSize: UInt32
        public let method: UInt16
        public let localHeaderOffset: UInt32
    }

    public let entries: [Entry]
    private let data: Data

    public convenience init(data: Data) throws {
        try self.init(data: data, maxUncompressedBytes: Self.maxUncompressedTotal)
    }

    init(data: Data, maxUncompressedBytes: Int) throws {
        // Copy so every index below is 0-based. A Data slice keeps the original buffer's
        // indices, and data[i] then traps even when i is inside the slice's count.
        let data = Data(data)
        self.data = data
        self.entries = try Self.readCentralDirectory(data)

        var totalUncompressed: UInt64 = 0
        for entry in entries {
            guard !entry.path.contains("..") else { throw ImportFailure.zipLimits }
            totalUncompressed += UInt64(entry.uncompressedSize)
        }
        guard totalUncompressed <= maxUncompressedBytes else { throw ImportFailure.tooLarge }
        for entry in entries {
            if entry.method == 0, entry.compressedSize != entry.uncompressedSize { throw ImportFailure.corrupt }
            if Double(entry.uncompressedSize) > Double(entry.compressedSize) * Self.maxCompressionRatio {
                throw ImportFailure.zipBomb
            }
        }
    }

    public func readEntry(_ entry: Entry) throws -> Data {
        let offset = Int(entry.localHeaderOffset)
        guard offset >= 0, offset + 30 <= data.count else { throw ImportFailure.corrupt }
        guard read32(at: offset) == 0x04034b50 else { throw ImportFailure.corrupt }

        let nameLen = Int(read16(at: offset + 26))
        let extraLen = Int(read16(at: offset + 28))
        let compressedSize = Int(entry.compressedSize)
        // nameLen/extraLen/compressedSize come from the file. Adding them can wrap.
        guard let headerEnd = Self.checkedAdd(offset, 30),
              let nameEnd = Self.checkedAdd(headerEnd, nameLen),
              let dataStart = Self.checkedAdd(nameEnd, extraLen),
              let dataEnd = Self.checkedAdd(dataStart, compressedSize),
              dataEnd <= data.count else { throw ImportFailure.corrupt }

        let compressed = data[dataStart..<dataEnd]

        switch entry.method {
        case 0:
            return Data(compressed)
        case 8:
            return try inflate(compressed, expectedSize: Int(entry.uncompressedSize))
        default:
            throw ImportFailure.corrupt
        }
    }

    public func readString(_ entry: Entry, encoding: String.Encoding = .utf8) throws -> String {
        let data = try readEntry(entry)
        guard let string = String(data: data, encoding: encoding) else { throw ImportFailure.corrupt }
        return string
    }

    public func entry(named path: String) -> Entry? {
        entries.first { $0.path == path }
    }

    public func entries(under directory: String) -> [Entry] {
        let prefix = directory.hasSuffix("/") ? directory : directory + "/"
        return entries.filter { $0.path.hasPrefix(prefix) && $0.path != prefix }
    }

    private func inflate(_ compressed: Data, expectedSize: Int) throws -> Data {
        guard expectedSize > 0 else { return Data() }

        let ratio = compressed.isEmpty ? Double.infinity : Double(expectedSize) / Double(compressed.count)
        guard ratio <= Self.maxCompressionRatio else { throw ImportFailure.zipBomb }

        var decompressed = Data(count: expectedSize)
        let result = compressed.withUnsafeBytes { src in
            decompressed.withUnsafeMutableBytes { dst in
                guard let srcPtr = src.baseAddress, let dstPtr = dst.baseAddress else { return 0 }
                return compression_decode_buffer(
                    dstPtr.assumingMemoryBound(to: UInt8.self), expectedSize,
                    srcPtr.assumingMemoryBound(to: UInt8.self), compressed.count,
                    nil,
                    COMPRESSION_ZLIB
                )
            }
        }
        guard result == expectedSize else { throw ImportFailure.corrupt }
        return decompressed
    }

    // MARK: - Central directory parsing

    private static func readCentralDirectory(_ data: Data) throws -> [Entry] {
        let eocdOffset = try findEOCD(data)
        let reader = DataReader(data)

        let entryCount = Int(reader.uint16(at: eocdOffset + 10))
        guard entryCount <= maxEntries else { throw ImportFailure.zipLimits }
        var offset = Int(reader.uint32(at: eocdOffset + 16))

        var entries: [Entry] = []
        entries.reserveCapacity(entryCount)

        for _ in 0..<entryCount {
            guard offset >= 0, let headerEnd = checkedAdd(offset, 46), headerEnd <= data.count else { throw ImportFailure.corrupt }
            let sig = reader.uint32(at: offset)
            guard sig == 0x02014b50 else { throw ImportFailure.corrupt }

            let method = reader.uint16(at: offset + 10)
            let compressedSize = reader.uint32(at: offset + 20)
            let uncompressedSize = reader.uint32(at: offset + 24)
            let nameLen = Int(reader.uint16(at: offset + 28))
            let extraLen = Int(reader.uint16(at: offset + 30))
            let commentLen = Int(reader.uint16(at: offset + 32))
            let localOffset = reader.uint32(at: offset + 42)

            guard let nameEnd = checkedAdd(headerEnd, nameLen), nameEnd <= data.count,
                  let extraEnd = checkedAdd(nameEnd, extraLen),
                  let next = checkedAdd(extraEnd, commentLen), next <= data.count else { throw ImportFailure.corrupt }
            let nameData = data[headerEnd..<nameEnd]
            let path = String(data: nameData, encoding: .utf8) ?? String(data: nameData, encoding: .ascii) ?? ""

            entries.append(Entry(
                path: path,
                uncompressedSize: uncompressedSize,
                compressedSize: compressedSize,
                method: method,
                localHeaderOffset: localOffset
            ))

            offset = next
        }

        return entries
    }

    private static func findEOCD(_ data: Data) throws -> Int {
        let minSize = 22
        guard data.count >= minSize else { throw ImportFailure.corrupt }

        let searchStart = max(0, data.count - 65557)
        for i in stride(from: data.count - minSize, through: searchStart, by: -1) {
            // The signature check needs four bytes. The loop starts at count - 22, so they exist.
            if data[i] == 0x50, data[i + 1] == 0x4b, data[i + 2] == 0x05, data[i + 3] == 0x06 {
                // A comment length that runs past the end is not an end-of-central-directory record.
                let commentLen = Int(UInt16(data[i + 20]) | UInt16(data[i + 21]) << 8)
                guard i + minSize + commentLen == data.count else { continue }
                return i
            }
        }
        throw ImportFailure.corrupt
    }

    /// nil when the sum would wrap. Length fields in a zip are untrusted.
    private static func checkedAdd(_ base: Int, _ extra: Int) -> Int? {
        guard extra >= 0, base <= Int.max - extra else { return nil }
        return base + extra
    }

    private func read16(at offset: Int) -> UInt16 {
        UInt16(data[offset]) | UInt16(data[offset + 1]) << 8
    }

    private func read32(at offset: Int) -> UInt32 {
        UInt32(data[offset]) | UInt32(data[offset + 1]) << 8
            | UInt32(data[offset + 2]) << 16 | UInt32(data[offset + 3]) << 24
    }
}

private struct DataReader {
    let data: Data
    init(_ data: Data) { self.data = data }

    /// Callers check that offset + width is inside `data` before reading.
    func uint16(at offset: Int) -> UInt16 {
        UInt16(data[offset]) | UInt16(data[offset + 1]) << 8
    }

    func uint32(at offset: Int) -> UInt32 {
        UInt32(data[offset]) | UInt32(data[offset + 1]) << 8
            | UInt32(data[offset + 2]) << 16 | UInt32(data[offset + 3]) << 24
    }
}
