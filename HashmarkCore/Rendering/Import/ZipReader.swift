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
        guard offset + 30 <= data.count else { throw ImportFailure.corrupt }
        guard read32(at: offset) == 0x04034b50 else { throw ImportFailure.corrupt }

        let nameLen = Int(read16(at: offset + 26))
        let extraLen = Int(read16(at: offset + 28))
        let dataStart = offset + 30 + nameLen + extraLen
        let compressedSize = Int(entry.compressedSize)
        guard dataStart + compressedSize <= data.count else { throw ImportFailure.corrupt }

        let compressed = data[dataStart..<(dataStart + compressedSize)]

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
            guard offset + 46 <= data.count else { throw ImportFailure.corrupt }
            let sig = reader.uint32(at: offset)
            guard sig == 0x02014b50 else { throw ImportFailure.corrupt }

            let method = reader.uint16(at: offset + 10)
            let compressedSize = reader.uint32(at: offset + 20)
            let uncompressedSize = reader.uint32(at: offset + 24)
            let nameLen = Int(reader.uint16(at: offset + 28))
            let extraLen = Int(reader.uint16(at: offset + 30))
            let commentLen = Int(reader.uint16(at: offset + 32))
            let localOffset = reader.uint32(at: offset + 42)

            guard offset + 46 + nameLen <= data.count else { throw ImportFailure.corrupt }
            let nameData = data[(offset + 46)..<(offset + 46 + nameLen)]
            let path = String(data: nameData, encoding: .utf8) ?? String(data: nameData, encoding: .ascii) ?? ""

            entries.append(Entry(
                path: path,
                uncompressedSize: uncompressedSize,
                compressedSize: compressedSize,
                method: method,
                localHeaderOffset: localOffset
            ))

            offset += 46 + nameLen + extraLen + commentLen
        }

        return entries
    }

    private static func findEOCD(_ data: Data) throws -> Int {
        let minSize = 22
        guard data.count >= minSize else { throw ImportFailure.corrupt }

        let searchStart = max(0, data.count - 65557)
        for i in stride(from: data.count - minSize, through: searchStart, by: -1) {
            if data[i] == 0x50, data[i+1] == 0x4b, data[i+2] == 0x05, data[i+3] == 0x06 {
                return i
            }
        }
        throw ImportFailure.corrupt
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

    func uint16(at offset: Int) -> UInt16 {
        UInt16(data[offset]) | UInt16(data[offset + 1]) << 8
    }

    func uint32(at offset: Int) -> UInt32 {
        UInt32(data[offset]) | UInt32(data[offset + 1]) << 8
            | UInt32(data[offset + 2]) << 16 | UInt32(data[offset + 3]) << 24
    }
}
