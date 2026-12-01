import SwiftTUIVendorGIF

#if canImport(Darwin)
  import Darwin
#elseif canImport(Android)
  import Android
#elseif canImport(Musl)
  import Musl
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(WASILibc)
  import WASILibc
#elseif canImport(ucrt)
  import CRT
#endif

extension AnimatedGIF {
  static func decode(contentsOf path: String, byteLimit: Int) throws -> AnimatedImageSequence {
    guard !path.utf8.contains(0) else { throw GIFFileError(path: path, code: EINVAL) }
    #if os(Windows)
      let opened = path.withCString(encodedAs: UTF16.self) { widePath in
        "rb".withCString(encodedAs: UTF16.self) { mode in
          unsafe _wfsopen(widePath, mode, _SH_DENYNO)
        }
      }
      guard let file = unsafe opened else { throw GIFFileError(path: path, code: errno) }
    #else
      guard let file = unsafe fopen(path, "rb") else { throw GIFFileError(path: path, code: errno) }
    #endif
    defer { unsafe fclose(file) }

    // Reject large regular files before allocating, then enforce the same limit
    // while reading streams or files that grow after this check.
    #if os(Windows)
      let size = unsafe _filelengthi64(_fileno(file))
    #else
      var metadata = stat()
      let size = unsafe fstat(fileno(file), &metadata) == 0 ? metadata.st_size : 0
    #endif
    guard byteLimit >= 0, size <= byteLimit else {
      throw GIF.DecodingError.resourceLimitExceeded(reason: "input bytes")
    }
    var bytes: [UInt8] = []
    var buffer = [UInt8](repeating: 0, count: min(65_535, byteLimit) + 1)
    while true {
      let remaining = byteLimit - bytes.count
      let count = min(buffer.count - 1, remaining) + 1
      let bytesRead = buffer.withUnsafeMutableBytes {
        unsafe fread($0.baseAddress!, 1, count, file)
      }
      let readError = errno
      guard bytesRead <= remaining else {
        throw GIF.DecodingError.resourceLimitExceeded(reason: "input bytes")
      }
      bytes.append(contentsOf: buffer.prefix(bytesRead))
      if unsafe ferror(file) != 0 {
        guard readError == EINTR else { throw GIFFileError(path: path, code: readError) }
        unsafe clearerr(file)
      } else if bytesRead < count {
        break
      }
    }
    return try decode(data: bytes)
  }
}

private struct GIFFileError: Error, CustomStringConvertible {
  let path: String
  let code: CInt

  var description: String { "Could not read GIF at '\(path)' (errno \(code))" }
}
