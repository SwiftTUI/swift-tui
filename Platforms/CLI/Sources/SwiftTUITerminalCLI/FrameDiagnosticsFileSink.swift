@_spi(Launch) import SwiftTUIRuntime

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(ucrt)
  import CRT
#endif

/// Writes per-frame diagnostics as tab-separated values to a file, for
/// `SWIFTTUI_TRACE=frame-diagnostics` and `--debug`. It derives the rich
/// record from the runtime's neutral ``RuntimeFrameSample`` and reuses the
/// shared TSV formatting, so the runtime carries no diagnostics logger of its
/// own. Apps that want richer profiling use `SwiftTUIProfiling`'s `.profiling()`.
@MainActor
final class FrameDiagnosticsFileSink: FrameDiagnosticSink {
  private let fileDescriptor: Int32
  private var headerWritten = false

  init?(path: String) {
    #if canImport(ucrt)
      var descriptor: CInt = -1
      _ = unsafe _sopen_s(
        &descriptor, path, _O_WRONLY | _O_CREAT | _O_TRUNC | _O_BINARY, _SH_DENYNO,
        _S_IREAD | _S_IWRITE)
    #else
      let descriptor = unsafe open(
        path, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW | O_CLOEXEC, 0o600)
    #endif
    guard descriptor >= 0 else {
      return nil
    }
    fileDescriptor = descriptor
  }

  deinit {
    #if os(Windows)
      _close(fileDescriptor)
    #else
      close(fileDescriptor)
    #endif
  }

  func record(_ sample: RuntimeFrameSample) {
    let record = FrameRecordDerivation.record(from: sample)
    if !headerWritten {
      writeLine(FrameDiagnosticsTSVFormatting.headerFields.joined(separator: "\t"))
      headerWritten = true
    }
    writeLine(FrameDiagnosticsTSVFormatting.fields(for: record).joined(separator: "\t"))
  }

  private func writeLine(_ line: String) {
    var data = line + "\n"
    data.withUTF8 { buffer in
      guard let base = buffer.baseAddress, buffer.count > 0 else {
        return
      }
      #if canImport(ucrt)
        _ = unsafe _write(fileDescriptor, base, UInt32(buffer.count))
      #else
        _ = unsafe write(fileDescriptor, base, buffer.count)
      #endif
    }
  }
}
