import Foundation
import Compression

class ZipBuilder {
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
            crc32: data.zipCRC32(),
            method: 0
        ))
    }

    func addDeflated(path: String, data: Data) {
        let compressed = deflateData(data)
        rawEntries.append(RawEntry(
            path: path,
            compressedData: compressed,
            uncompressedSize: UInt32(data.count),
            crc32: data.zipCRC32(),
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
            out.appendUInt32(0x04034b50)
            out.appendUInt16(20)
            out.appendUInt16(0)
            out.appendUInt16(entry.method)
            out.appendUInt16(0)
            out.appendUInt16(0)
            out.appendUInt32(entry.crc32)
            out.appendUInt32(UInt32(entry.compressedData.count))
            out.appendUInt32(entry.uncompressedSize)
            out.appendUInt16(UInt16(nameData.count))
            out.appendUInt16(0)
            out.append(nameData)
            out.append(entry.compressedData)
        }

        let cdStart = out.count
        for (i, entry) in rawEntries.enumerated() {
            let nameData = Data(entry.path.utf8)
            out.appendUInt32(0x02014b50)
            out.appendUInt16(20)
            out.appendUInt16(20)
            out.appendUInt16(0)
            out.appendUInt16(entry.method)
            out.appendUInt16(0)
            out.appendUInt16(0)
            out.appendUInt32(entry.crc32)
            out.appendUInt32(UInt32(entry.compressedData.count))
            out.appendUInt32(entry.uncompressedSize)
            out.appendUInt16(UInt16(nameData.count))
            out.appendUInt16(0)
            out.appendUInt16(0)
            out.appendUInt16(0)
            out.appendUInt16(0)
            out.appendUInt32(0)
            out.appendUInt32(UInt32(localOffsets[i]))
            out.append(nameData)
        }
        let cdEnd = out.count

        out.appendUInt32(0x06054b50)
        out.appendUInt16(0)
        out.appendUInt16(0)
        out.appendUInt16(UInt16(rawEntries.count))
        out.appendUInt16(UInt16(rawEntries.count))
        out.appendUInt32(UInt32(cdEnd - cdStart))
        out.appendUInt32(UInt32(cdStart))
        out.appendUInt16(0)

        return out
    }

    private func deflateData(_ data: Data) -> Data {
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

extension Data {
    mutating func appendUInt16(_ value: UInt16) {
        var v = value.littleEndian
        append(Data(bytes: &v, count: 2))
    }

    mutating func appendUInt32(_ value: UInt32) {
        var v = value.littleEndian
        append(Data(bytes: &v, count: 4))
    }

    func zipCRC32() -> UInt32 {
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
