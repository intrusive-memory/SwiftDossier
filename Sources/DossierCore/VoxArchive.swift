import Compression
import Foundation

/// Reads `manifest.json` out of a `.vox`, which vox-format makes a ZIP archive. Only what that
/// needs: the end-of-central-directory record, the central directory, one local header, and the
/// stored or deflated entry. No ZIP64, encryption or multi-disk archive: those read as `nil`.
enum VoxArchive {
  /// The largest manifest read, uncompressed. A `.vox` manifest is a few kilobytes.
  static let manifestLimit = 16 * 1024 * 1024

  /// `manifest.json`'s bytes, or `nil` when the file isn't a ZIP archive this reads, or has none.
  static func manifest(at url: URL) -> Data? {
    guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
    defer { try? handle.close() }
    return try? entry(named: "manifest.json", in: handle)
  }

  private static func entry(named wanted: String, in handle: FileHandle) throws -> Data? {
    let size = try handle.seekToEnd()
    // The end record is 22 bytes, plus a comment of up to 65,535.
    let tailLength = min(size, 22 + 65_535)
    try handle.seek(toOffset: size - tailLength)
    guard let tail = try handle.read(upToCount: Int(tailLength)).map(Array.init), tail.count >= 22 else { return nil }
    var end: Int?
    var index = tail.count - 22
    while index >= 0 {
      if tail.u32(index) == 0x0605_4B50 { end = index; break }
      index -= 1
    }
    guard let end else { return nil }
    let entries = Int(tail.u16(end + 10))
    let directorySize = UInt64(tail.u32(end + 12))
    let directoryOffset = UInt64(tail.u32(end + 16))
    guard directoryOffset != 0xFFFF_FFFF, directoryOffset + directorySize <= size else { return nil }

    try handle.seek(toOffset: directoryOffset)
    guard let directory = try handle.read(upToCount: Int(directorySize)).map(Array.init),
      directory.count == Int(directorySize)
    else { return nil }
    var cursor = 0
    for _ in 0..<entries {
      guard cursor + 46 <= directory.count, directory.u32(cursor) == 0x0201_4B50 else { return nil }
      let flags = directory.u16(cursor + 8)
      let method = directory.u16(cursor + 10)
      let compressed = UInt64(directory.u32(cursor + 20))
      let uncompressed = Int(directory.u32(cursor + 24))
      let nameLength = Int(directory.u16(cursor + 28))
      let extraLength = Int(directory.u16(cursor + 30))
      let commentLength = Int(directory.u16(cursor + 32))
      let localOffset = UInt64(directory.u32(cursor + 42))
      guard cursor + 46 + nameLength <= directory.count else { return nil }
      let name = String(decoding: directory[(cursor + 46)..<(cursor + 46 + nameLength)], as: UTF8.self)
      cursor += 46 + nameLength + extraLength + commentLength
      guard name == wanted else { continue }
      guard flags & 0x1 == 0, uncompressed <= manifestLimit, compressed <= UInt64(manifestLimit) else { return nil }

      try handle.seek(toOffset: localOffset)
      guard let local = try handle.read(upToCount: 30).map(Array.init), local.count == 30,
        local.u32(0) == 0x0403_4B50
      else { return nil }
      let dataOffset = localOffset + 30 + UInt64(local.u16(26)) + UInt64(local.u16(28))
      guard dataOffset + compressed <= size else { return nil }
      try handle.seek(toOffset: dataOffset)
      guard let body = try handle.read(upToCount: Int(compressed)), body.count == Int(compressed) else { return nil }
      switch method {
      case 0: return body
      case 8: return inflate(body, size: uncompressed)
      default: return nil
      }
    }
    return nil
  }

  /// Raw DEFLATE (RFC 1951), which is what the Compression framework's ZLIB algorithm decodes.
  private static func inflate(_ data: Data, size: Int) -> Data? {
    guard size > 0 else { return Data() }
    var output = [UInt8](repeating: 0, count: size)
    let written = data.withUnsafeBytes { source -> Int in
      guard let base = source.bindMemory(to: UInt8.self).baseAddress else { return 0 }
      return compression_decode_buffer(&output, size, base, data.count, nil, COMPRESSION_ZLIB)
    }
    return written == size ? Data(output) : nil
  }
}

extension Array where Element == UInt8 {
  fileprivate func u16(_ at: Int) -> UInt16 { UInt16(self[at]) | UInt16(self[at + 1]) << 8 }
  fileprivate func u32(_ at: Int) -> UInt32 {
    UInt32(self[at]) | UInt32(self[at + 1]) << 8 | UInt32(self[at + 2]) << 16 | UInt32(self[at + 3]) << 24
  }
}
